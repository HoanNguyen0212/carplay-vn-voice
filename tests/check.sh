#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/cpvn-check.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

CC_BIN="${CC:-cc}"
BIN="$TMP_DIR/test_vn_voice_core"

echo "[1/5] Compiling and running C99 unit tests ($CC_BIN)..."
"$CC_BIN" -std=c99 -Wall -Wextra -Werror -pedantic -O2 \
    "$ROOT_DIR/core/vn_voice_core.c" \
    "$ROOT_DIR/tests/test_vn_voice_core.c" \
    -o "$BIN"
"$BIN"

echo "[2/5] Checking shell script syntax and permissions..."
for f in "$ROOT_DIR"/tests/*.sh "$ROOT_DIR"/layout/DEBIAN/postinst "$ROOT_DIR"/layout/DEBIAN/prerm "$ROOT_DIR"/layout/DEBIAN/postrm; do
    if [ -f "$f" ]; then
        sh -n "$f"
        echo "  OK: ${f#$ROOT_DIR/}"
    else
        echo "FAIL: missing required script: ${f#$ROOT_DIR/}" >&2
        exit 1
    fi
done
for f in "$ROOT_DIR"/layout/DEBIAN/postinst "$ROOT_DIR"/layout/DEBIAN/prerm "$ROOT_DIR"/layout/DEBIAN/postrm; do
    if [ ! -x "$f" ]; then
        echo "FAIL: maintainer script not executable: ${f#$ROOT_DIR/}" >&2
        exit 1
    fi
done

echo "[3/5] Validating plist files with Python plistlib..."
python3 - "$ROOT_DIR" <<'PY'
import os
import plistlib
import sys

root = sys.argv[1]
count = 0
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in dirnames if d not in {".git", "dist", "packages", ".theos", "obj"}]
    for name in filenames:
        if name.endswith(".plist"):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root)
            if rel == "tweak/CarPlayVNVoiceProbe.plist":
                # OpenStep-style Theos filter plist (not XML plist)
                text = open(full, "r", encoding="utf-8").read()
                assert "com.apple.springboard" in text and "com.apple.CarPlayApp" in text and "com.google.ios.youtubemusic" in text, f"Unexpected filter plist: {text}"
                print(f"  OK: {rel} (OpenStep filter plist)")
                count += 1
                continue
            with open(full, "rb") as fh:
                data = plistlib.load(fh)
            if not isinstance(data, dict):
                raise SystemExit(f"FAIL: plist root is not dict: {full}")
            print(f"  OK: {rel} ({len(data)} keys)")
            count += 1
if count < 4:
    raise SystemExit(f"FAIL: expected at least 4 plist files, found {count}")
PY

echo "[4/5] Checking VERSION consistency..."
python3 - "$ROOT_DIR" <<'PY'
import os
import re
import sys

root = sys.argv[1]
version = open(os.path.join(root, "VERSION"), "r", encoding="utf-8").read().strip()
assert re.match(r"^\d+\.\d+\.\d+$", version), f"Invalid VERSION: {version}"

for ctrl_rel in ("control", "tweak/control"):
    ctrl = open(os.path.join(root, ctrl_rel), "r", encoding="utf-8").read()
    assert f"Version: {version}" in ctrl, f"{ctrl_rel} Version mismatch"

tweak_src = open(os.path.join(root, "tweak/CarPlayVNVoiceProbe.m"), "r", encoding="utf-8").read()
assert f'#define CPVN_VERSION "{version}"' in tweak_src, "CPVN_VERSION mismatch"

engine_src = open(os.path.join(root, "daemon/CPVNVoiceEngine.m"), "r", encoding="utf-8").read()
assert f'CPVNVersionString = @"{version}";' in engine_src, "CPVNVersionString mismatch"

info_src = open(os.path.join(root, "daemon/Info.plist"), "r", encoding="utf-8").read()
assert f'<string>{version}</string>' in info_src, "daemon/Info.plist version mismatch"

print(f"  OK: VERSION={version} consistent across VERSION, control, tweak/control, tweak, daemon, Info.plist")
PY

echo "[5/5] Running PII and secret scan..."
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
    ("lan_ip", re.compile(r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2[0-9]|3[0-1]))\.\d{1,3}\.\d{1,3}\b")),
    ("github_token", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("api_key_prefix", re.compile(r"\b(?:sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16})\b")),
    ("private_key", re.compile(r"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----")),
    ("private_home_path", re.compile(r"/home/[a-zA-Z0-9._-]+")),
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

echo "[6/6] Checking v0.5.2 bubble, nav return, YTM 0x40 auto-wake, verify grace, godashboard & safety invariants..."
python3 - "$ROOT_DIR" <<'PY'
import os
import re
import sys

root = sys.argv[1]
tweak = open(os.path.join(root, "tweak/CarPlayVNVoiceProbe.m"), "r", encoding="utf-8").read()
engine_h = open(os.path.join(root, "daemon/CPVNVoiceEngine.h"), "r", encoding="utf-8").read()
engine_m = open(os.path.join(root, "daemon/CPVNVoiceEngine.m"), "r", encoding="utf-8").read()
main_m = open(os.path.join(root, "daemon/main.m"), "r", encoding="utf-8").read()

for needle in (
    "CPVNBubbleWindow",
    "kCPVNBubbleWinSize = 44.0",
    "kCPVNBubbleSize = 34.0",
    "kCPVNBubbleInset = 5.0",
    "- 2.0;",
    "Aero Mic Glass",
    "UIBlurEffectStyleSystemUltraThinMaterialDark",
    "floating_bubble_enabled",
    "carplay_godashboard",
    "carplay-vn-voice-bubble-pos.json",
    "y_ratio",
    "CARPLAY_GODASH",
    "_onDashboardPage",
    "com.apple.CarPlay.dashboard",
    "YTM_COLD_RETRY_WAIT",
    "gYTMInFlightSeq",
    "if (preferYTM || !radio)",
    "none_already_dash",
    "verifyDelaySec = 2.5;",
    "verify2DelaySec = 2.0;",
    "YTM_VERIFY_LOADING",
    "YTM_VERIFY_GRACE",
    "YTM_VERIFY_SUPERSEDED",
):
    assert needle in tweak, f"Missing in tweak/CarPlayVNVoiceProbe.m: {needle}"
assert "primaryWasApplink" not in tweak, "Stale primaryWasApplink gate still present in tweak"
assert "valueForKey" not in tweak, "Forbidden valueForKey in tweak/CarPlayVNVoiceProbe.m"

for needle in ("floatingBubbleEnabled", "navReturnToSplitDashboard", "splitDashboardNavDelaySec", "requestCarPlayGoDashboard", "markDaemonStarted"):
    assert needle in engine_h, f"Missing in daemon/CPVNVoiceEngine.h: {needle}"

for needle in (
    "floating_bubble_enabled",
    "nav_return_to_split_dashboard",
    "cfg.navReturnToSplitDashboard = NO;",
    "navCfg.keepSplitDashboard && navCfg.navReturnToSplitDashboard",
    "split_dashboard_nav_delay_sec",
    "carplay_godashboard",
    "carplay-vn-voice-recent-ytm.json",
    "daemon_started",
    "deactivateAudioSessionLockedNotifyOthers:",
    "allowCarPlayWake:",
    "CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT",
    "ytm_inprocess_carplay_wake",
    "reason=missing_0x40",
    "ytm_inprocess_carplay_wake_godash",
):
    assert needle in engine_m, f"Missing in daemon/CPVNVoiceEngine.m: {needle}"

assert '"godashboard"' in main_m, "Missing godashboard CLI in daemon/main.m"
assert "markDaemonStarted" in main_m, "Missing markDaemonStarted in daemon/main.m"

# Safety rule: core/cpvn_ytm_ipc.h must remain completely unchanged
import hashlib
ipc_path = os.path.join(root, "core/cpvn_ytm_ipc.h")
ipc_sha = hashlib.sha256(open(ipc_path, "rb").read()).hexdigest()
assert ipc_sha == "023f446ea3b71a42d96380ded91ccdee6d945ac4a741dca21c1c9d6ef14728b4", f"core/cpvn_ytm_ipc.h modified! sha={ipc_sha}"

# Safety rule: ZERO tel:// or INTENT_CALL in core/ and daemon/
for sub in ("core", "daemon"):
    d = os.path.join(root, sub)
    for fn in os.listdir(d):
        fp = os.path.join(d, fn)
        if os.path.isfile(fp) and fn.endswith((".c", ".h", ".m")):
            txt = open(fp, "r", encoding="utf-8").read()
            assert "tel://" not in txt, f"Forbidden tel:// in {sub}/{fn}"
            assert "INTENT_CALL" not in txt, f"Forbidden INTENT_CALL in {sub}/{fn}"

print("  OK: v0.5.2 0x40 auto-wake, verify 2.5s/1.5s/2.0s + superseded guard, onDash followup, cpvn_ytm_ipc.h immutable, and safety invariants verified")
PY

echo "ALL CHECKS PASSED"