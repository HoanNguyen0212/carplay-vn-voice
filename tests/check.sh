#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/cpvn-check.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

CC_BIN="${CC:-cc}"
BIN="$TMP_DIR/test_vn_voice_core"

echo "[1/3] Compiling and running C99 unit tests ($CC_BIN)..."
"$CC_BIN" -std=c99 -Wall -Wextra -Werror -pedantic -O2 \
    "$ROOT_DIR/core/vn_voice_core.c" \
    "$ROOT_DIR/tests/test_vn_voice_core.c" \
    -o "$BIN"
"$BIN"

echo "[2/3] Checking shell script syntax..."
for f in "$ROOT_DIR"/tests/*.sh; do
    if [ -f "$f" ]; then
        sh -n "$f"
        echo "  OK: ${f#$ROOT_DIR/}"
    fi
done

echo "[3/3] Running PII and secret scan..."
python3 - "$ROOT_DIR" <<'PY'
import os
import re
import subprocess
import sys

root = sys.argv[1]
if os.path.isdir(os.path.join(root, ".git")):
    out = subprocess.check_output(["git", "-C", root, "ls-files", "-z"])
    rel_files = [p.decode("utf-8", "replace") for p in out.split(b"\0") if p]
else:
    rel_files = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in {".git", "dist", "packages", ".theos", "obj"}]
        for name in filenames:
            full = os.path.join(dirpath, name)
            rel_files.append(os.path.relpath(full, root))

patterns = [
    ("tailscale_ip", re.compile(r"\b100\.(?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.\d{1,3}\.\d{1,3}\b")),
    ("lan_192_168_31", re.compile(r"\b192\.168\.31\.\d{1,3}\b")),
    ("github_token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("api_key_prefix", re.compile(r"\b(?:sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16})\b")),
    ("private_key", re.compile(r"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----")),
    ("email", re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")),
]

allowed_emails = {
    "git@github.com",
}

hits = []
for rel in rel_files:
    full = os.path.join(root, rel)
    if not os.path.isfile(full):
        continue
    try:
        with open(full, "r", encoding="utf-8", errors="strict") as fh:
            text = fh.read()
    except (UnicodeDecodeError, OSError):
        continue
    for lineno, line in enumerate(text.splitlines(), 1):
        for label, pat in patterns:
            for m in pat.finditer(line):
                val = m.group(0)
                if label == "email" and (val in allowed_emails or val.endswith("@users.noreply.github.com")):
                    continue
                hits.append(f"{rel}:{lineno} [{label}] {val}")

if hits:
    print("FAIL: PII/secret scan found matches:", file=sys.stderr)
    for h in hits:
        print("  " + h, file=sys.stderr)
    sys.exit(1)

print(f"  OK: scanned {len(rel_files)} files, 0 findings")
PY

echo "ALL CHECKS PASSED"
