# Changelog

All notable changes to this project will be documented in this file.

## [0.1.0] - 2026-12-22

### Added
- Pure-C99 Vietnamese voice command core (`core/vn_voice_core.h`, `core/vn_voice_core.c`) with zero external dependencies:
  - UTF-8 lowercase matching for accented and unaccented Vietnamese commands across navigation, nav stop, YouTube Music, YouTube video, and media control intents.
  - Strict RFC-3986 percent-encoding for UTF-8 Vietnamese queries and `comgooglemaps://` URL builder.
  - InnerTube `WEB_REMIX` JSON payload builder (`hl=vi`, `gl=VN`, optional songs-only filter) with safe JSON escaping.
  - Strict 11-character `videoId` extractor and `youtubemusic://` / `youtube://` watch URL builders.
- Strict unit test suite (`tests/test_vn_voice_core.c`) and validation runner (`tests/check.sh`) covering C99 `-Wall -Wextra -Werror`, shell syntax checks, and privacy/secret scan.
- Step 1 passive read-only CarPlay steering-wheel probe tweak (`tweak/`):
  - Targets `com.apple.springboard` and `com.apple.CarPlayApp` only (strictly isolated from Google Maps, VietMap Live, CarPlayTemplateUIHost, GMapHUD, and Mazda CMU).
  - Zero private framework link-time dependencies (`dlopen`/`dlsym`/`NSClassFromString` at runtime).
  - Dynamic selector & ObjC type-encoding introspection and ABI-checked passive logging hooks for `SiriActivationService`, `SiriLongPressButtonSource`, and `SBAssistantController`.
  - Logs non-sensitive metadata only to `/var/jb/tmp/carplay-vn-voice-probe.log` (128 KB cap, truncate-on-overflow).
  - One-shot environment probe for `SFSpeechRecognizer` (`vi-VN`), `AVSpeechSynthesisVoice` (`vi-VN`), and URL scheme availability.
- Phase 2 companion helper app scaffold (`app/Info.plist`, `app/README.md`).
- Technical architecture design document (`docs/ARCHITECTURE.md`).
- GitHub Actions CI workflow (`.github/workflows/build.yml`) with Linux unit tests and macOS-15 rootless Theos `.deb` build and verification.
