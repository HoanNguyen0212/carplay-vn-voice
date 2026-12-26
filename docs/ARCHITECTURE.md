# Architecture — CarPlay VN Voice

## Design Goals

1. **No external servers / LLMs:** Vietnamese speech recognition (`SFSpeechRecognizer` `vi-VN`, server-assisted on A9 when `supportsOnDeviceRecognition == 0`), pure-C99 intent parsing, synthesized PCM audio chimes, and optional Vietnamese TTS confirmation run directly via iOS system frameworks and public YouTube Music InnerTube search.
2. **Strict isolation:** No code or hook interaction with GMapHUD, Google Maps, VietMap Live, `CarPlayTemplateUIHost`, or Mazda CMU.
3. **Privacy-safe runtime logging:** Never log raw transcripts, destinations, song names, or URL queries. Logs record only intent name, byte length, status, latency, and allowlisted URL scheme + ok/fail.

---

## Verified iOS 15.8.8 + Mazda CX-5 Runtime Facts

From the `v0.1.0` passive probe on iOS 15.8.8 (iPhone SE 1st gen / A9) connected to Mazda CX-5 CarPlay:

- CarPlay steering-wheel voice button (`com.apple.CarPlayApp`, `buttonIdentifier == 5`):
  - `SiriLongPressButtonSource -speechInteractionActivityWithTimestamp:` (`@24@0:8d16`)
  - `SiriLongPressButtonSource -didRecognizeButtonSinglePressUp` (`v16@0:8`)
  - Also hooked: `-didRecognizeLongPress` (`v16@0:8`), `-prepareForActivationWithTimestamp:` (`@24@0:8d16`)
- SpringBoard (`com.apple.springboard`):
  - `SiriActivationService -activationRequestFromButtonIdentifier:context:` (`v32@0:8q16@24`)
  - `SiriActivationService -handleActivationRequest:` (`B24@0:8@16`)
  - `SiriActivationService -buttonDownFromButtonIdentifier:timestamp:context:` (`v40@0:8q16d24@32`)
  - `SiriActivationService -buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context:` (`v48@0:8q16@24d32@40`)
- Installed URL schemes: `comgooglemaps://` (yes), `youtubemusic://` (yes), `youtube://` (no).
- Speech & TTS: `Assistant Enabled=1`, `Dictation Enabled=1`, `SFSpeechRecognizer(vi-VN)` supported with `supportsOnDeviceRecognition=0` (requires 4G server-assisted recognition), `AVSpeechSynthesisVoice(vi)` count `0` (synthesized PCM WAV chimes are mandatory).

---

## `v0.2.0` Unified Architecture

```text
Mazda CX-5 Steering-Wheel Voice Button (buttonIdentifier == 5)
        |
        v
CarPlayVNVoiceProbe.dylib (com.apple.CarPlayApp & com.apple.springboard only)
        |-- Gated strictly on: enabled && carPlayConnected && buttonIdentifier == 5
        |-- Suppresses Siri & posts debounced Darwin notify: com.hoan.carplayvnvoice.trigger
        |-- Keeps assertion-returning methods passive (-prepareForActivation..., -speechInteractionActivity...)
        '-- Exposes com.hoan.carplayvnvoice.openurl bridge in SpringBoard
             (strict allowlist: comgooglemaps://, youtubemusic://, youtube://)
        |
        v
carplay-vn-voiced (/var/jb/usr/libexec/carplay-vn-voiced, UserName=mobile, ProcessType=Interactive)
        |-- 1. Pick vi* locale, verify speech auth & availability
        |-- 2. AVAudioSession PlayAndRecord (AllowBluetooth | DuckOthers | DefaultToSpeaker)
        |      Prefer AVAudioSessionPortCarAudio, fallback AVAudioSessionPortBluetoothHFP
        |-- 3. Play synthesized 16-bit PCM WAV listen chime (880 -> 1175 Hz, ~140 ms)
        |-- 4. AVAudioEngine tap -> SFSpeechAudioBufferRecognitionRequest (requiresOnDeviceRecognition=NO)
        |      Safety timers: no_speech=4.5s, silence=1.4s, hard_max=8.0s
        |-- 5. Mandatory teardown on EVERY exit path:
        |      cancel timers -> stop engine -> removeTap -> endAudio -> finish/cancel task
        |      -> setCategory(Playback, MixWithOthers) -> setActive(NO, NotifyOthersOnDeactivation)
        |-- 6. cpvn_parse_command() (core/vn_voice_core.c)
        |-- 7. Confirm/error chime (+ optional vi AVSpeechSynthesizer only if installed)
        '-- 8. Dispatch:
               - NAVIGATE     -> comgooglemaps://?daddr=<enc>&directionsmode=driving
               - NAV_STOP     -> confirm chime + ack status
               - PLAY_YTMUSIC -> InnerTube WEB_REMIX (songs_only=1 -> 0 fallback) -> youtubemusic://watch?v=<id>
               - PLAY_YOUTUBE -> InnerTube WEB_REMIX (songs_only=0) -> youtube:// (fallback youtubemusic://)
               - MEDIA_*      -> dlopen MediaRemote MRMediaRemoteSendCommand (0/1/4/5)
```

### Why a `mobile` Interactive LaunchDaemon Instead of SpringBoard

SpringBoard lacks `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` and should not run audio capture directly. Running `carplay-vn-voiced` as `UserName = mobile` with embedded `__TEXT,__info_plist`, TCC entitlements, and `ProcessType = Interactive` (never `Background`, avoiding the 6 MB jetsam limit) isolates all audio, speech, and network I/O outside SpringBoard and CarPlayApp.

### Audio Session Safety Invariant

Every termination path (final transcript, silence timeout, no-speech timeout, hard-max timeout, cancel notification, second trigger, error, `SIGTERM`/`SIGINT`) stops the engine tap, closes the recognition task, restores `AVAudioSessionCategoryPlayback` with `AVAudioSessionCategoryOptionMixWithOthers`, and calls `setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation` so CarPlay immediately exits HFP/voice audio routing and resumes stereo music.

### URL Dispatch Bridge & Allowlist

The daemon attempts `LSApplicationWorkspace openSensitiveURL:withOptions:` (`UnlockDevice=NO`, `PromptUnlockDevice=NO`) directly first, with an atomic fallback write to `/var/jb/tmp/carplay-vn-voice-openurl.txt` + Darwin notification `com.hoan.carplayvnvoice.openurl`. SpringBoard opens the file with `O_NOFOLLOW`, unlinks immediately, enforces a 2048-byte limit and strict scheme allowlist (`comgooglemaps://`, `youtubemusic://`, `youtube://`), opens via `LSApplicationWorkspace` (fallback `UIApplication openURL:options:completionHandler:`), and logs only scheme + ok/fail.

### Pure-C99 Core (`core/`)

Portable C99 (`-std=c99 -Wall -Wextra -Werror -pedantic`) with zero external dependencies:
- Byte-length-preserving UTF-8 Vietnamese case folding.
- Exact-before-prefix intent matching across navigation (including natural driving phrases), nav stop, YouTube Music (`bat bai`, `bat nhac <query>`, while exact `bat nhac` stays `MEDIA_PLAY`), YouTube, and media controls (`pause`, `play`, `next`, `prev`).
- Strict RFC-3986 percent-encoding, Google Maps deep-link builder, InnerTube `WEB_REMIX` JSON payload builder, strict 11-character `videoId` extractor, and watch URL builders.

### Rootless Packaging & Maintainer Scripts

The root `Makefile` aggregates `SUBPROJECTS = tweak daemon`, creates `/usr/bin/carplay-vn-voice-ctl -> ../libexec/carplay-vn-voiced` in `after-stage` (without double `/var/jb` prefix), and enforces permissions in `before-package` (including `0755` on `/Library/Application Support/CarPlayVNVoice/voices` and `0644` on all 10 bundled `.m4a` clips). `layout/DEBIAN/postinst` and `prerm` use bounded `launchctl` invocations targeting `system/com.hoan.carplayvnvoice` and never call `sbreload`.

---

## `v0.3.0` Additions (HUD, Bundled Neural Voice Prompts, CarBridge YTM Routing)

### CarPlay Voice HUD Overlay
- **IPC:** Daemon atomically writes `/var/jb/tmp/carplay-vn-voice-hud.json` (temp file + `chmod 0644` + `rename`, max 4096 bytes) and posts `com.hoan.carplayvnvoice.hud`. `CarPlayVNVoiceProbe.dylib` (only when `gIsCarPlayApp == YES` and `hud_enabled == YES`) reads with `O_RDONLY | O_NOFOLLOW` on the main queue.
- **Window & safety:** `CPVNHudWindow : UIWindow` overrides `_canBecomeKeyWindow` (`NO`), `canBecomeFocused` (`NO`), and `hitTest:withEvent:` (`nil`), never calls `makeKeyAndVisible`, attaches to `CARDashboard.windowScene`, rebuilds cleanly on scene changes, clamps `windowLevel` to `MAX(UIWindowLevelStatusBar + 100, MAX(statusBarWindow, notificationWindow) + 20) <= 2500`, and honors `CARDashboard.statusBarInsets`.
- **Lifecycle:** Emits `listening` (with ~120 ms throttled mic RMS levels driving 4 waveform bars and live partial transcript), `processing`, `result` (`auto_hide_ms = 2000`), `error` (`auto_hide_ms = 2200`), and `hide`. Older hides are canceled by monotonic `seq`, and active phases carry a 15-second hard safety auto-hide.

### Bundled Vietnamese Neural Voice Prompts
- 10 compact mono 24 kHz AAC `.m4a` clips generated with `edge-tts` (`vi-VN-HoaiMyNeural`) live under `/var/jb/Library/Application Support/CarPlayVNVoice/voices/`.
- `voice_prompt_mode` controls playback priority (`bundled_first` default, `system_first`, `bundled_only`, `system_only`, `off`), gated by `tts_confirmation` (default `true`). Playback uses `AVAudioPlayer` + `AVAudioPlayerDelegate` + `dispatch_semaphore_t` capped at `2.8s` before audio session teardown.

### YouTube Music CarBridge Routing & Diagnostics
- `comgooglemaps://` and `maps://` always dispatch natively via `CARDashboard` first.
- `youtubemusic://` and `youtube://` respect `ytm_route_mode` (`carbridge` default, `phone_only`, `carplay_native`). In `carbridge` mode, the daemon optionally tries `ytm_carbridge_bundle_id`, launches the full URL on iPhone so jailbroken YouTube Music plays immediately, and (when `ytm_open_carbridge_portal == YES`) posts `com.hoan.carplayvnvoice.carplay_focus` (`.ack`) to focus a non-stock URL handler, CarBridge Portal, or CarBridge-bridged target without launching the stock native CarPlay template.
- Read-only `dump-carplay` (`com.hoan.carplayvnvoice.carplay_dump` / `.ack`) writes `/var/jb/tmp/carplay-vn-voice-carplay-apps.json` with dashboard bounds, `statusBarInsets`, window levels, `identifierToAppInfoMap` flags, URL handlers, and CarBridge plist keys.

---

## `v0.3.1` Fixes (Button 5 Pass-Through, Startup Grace, CarBridge Enumeration, Prompt Timeout)

### Button 5 Pass-Through & CarPlay Startup Grace
- Live iOS 15.8.8 Mazda CX-5 logs showed real steering-wheel talk presses fire `buttonIdentifier == 6`, whereas CarPlay startup and CarPlay Home presses fire `buttonIdentifier == 5`.
- Defaults are now `intercept_carplay_btn5 = NO`, `intercept_carplay_btn6 = YES`, `intercept_short_press = NO`, `intercept_long_press = YES`, and `carplay_startup_grace_sec = 5.0` (range `0.0..60.0`).
- `CarPlay.app` records `CLOCK_UPTIME_RAW` milliseconds in Darwin notify state `com.hoan.carplayvnvoice.carplay_init_ts` at the end of `cpvn_install_tweak()`. Both `CarPlay.app` and `SpringBoard` skip posting voice triggers inside the grace window (`grace_skip=1`).
- `hk_SAS_btnUp` requires `intercept_carplay_btn5 && intercept_short_press` for `btn == 5`, while keeping `btn == 6` fallback trigger + full Siri suppression.

### CarBridge App Enumeration & Focus Resolution
- `cpvn_scan_carbridge_plists()` scans both `/var/mobile/Library/Preferences` and `/var/jb/var/mobile/Library/Preferences`.
- `dump-carplay` enumerates both `CARDashboard.identifierToAppInfoMap` (`source=scene_map`) and `sharedApplicationLibrary.allInstalledApplications` (`source=app_lib`, sorted by `bundle_id`), including `cb_bridged`, `source`, and `app_lib_count`.
- `CARPLAY_FOCUS` resolves via `appLib` (`applicationInfoForBundleIdentifier:` + `allInstalledApplications`) and `idMap` in strict priority order: `ytm_carbridge_bundle_id` -> `com.leftyfl1p.carbridge13.link.<stockId>` -> `carbridge` suffix or `CBBridged` stock match -> non-stock URL handler -> `carbridge_portal_bundle_id` -> auto-detected CarBridge Portal (`com.leftyfl1p.carbridge13` first, excluding `.link.`) -> stock bundle only when `!hasDecl && inPlist`.

### Voice Clip Playback Timeout
- `playBundledVoiceKey:maxWaitSec:` now waits `clipDuration + 1.40s` clamped to `[2.0, 4.5]` seconds (previously `clipDuration + 0.40s`, capped at `2.8s`) to accommodate CarAudio output wake-up latency.

---

## `v0.3.2` Fixes (AppLink URLs, Locked-iPhone CarBridge Delivery, Audio Release Order, VN Parser & Spoken Numbers)

### Official iOS AppLink URLs
- `cpvn_build_ytm_watch_url()` now includes `music.youtube.com` (`youtubemusic://music.youtube.com/watch?v=<id>`).
- `cpvn_build_ytm_applink_url()` builds `vnd.youtube.music://music.youtube.com/watch?v=<id>&list=RDAMVM<id>&feature=applinks` (falling back to `youtubemusic://` when `vnd.youtube.music` is unavailable, optional radio queue). `cpvn_build_yt_applink_url()` builds `vnd.youtube://www.youtube.com/watch?v=<id>&feature=applinks` (fallback `youtube://watch?v=<id>`).
- Both daemon and tweak allow `vnd.youtube.music://` and `vnd.youtube://`, mapping them to `com.google.ios.youtubemusic` / `com.google.ios.youtube`.

### Locked-iPhone CarBridge URL Delivery
- `cpvn_resolve_carbridge_target()` unifies strict CarBridge resolution between `CARPLAY_FOCUS` and `CARPLAY_OPENURL` (including direct `CBBridged` stock lookup without ever launching an unbridged stock native CarPlay template).
- `CARPLAY_OPENURL` supports sentinel `preferredBundle = "__carbridge__"` to deliver `CARActivationSettingURL = url` directly to the CarBridge-bridged target via `CARDashboard handleEvent:` even while the iPhone is locked.
- `carbridge` routing order: explicit `ytm_carbridge_bundle_id` -> `CARPLAY_OPENURL` (`__carbridge__`) -> fallback `dispatchURLOnPhone` + `CARPLAY_FOCUS`. Optional `ytm_route_mode = "carbridge_dual"` dispatches on phone then opens `__carbridge__` on CarPlay.

### Audio Session Release Ordering
- Intent execution is split into `prepareUtterance:outIntent:outDeferAudio:outQuery:` and `dispatchPreparedResult:intent:`.
- For `PLAY_YTMUSIC`, `PLAY_YOUTUBE`, `MEDIA_PLAY`, `MEDIA_NEXT`, and `MEDIA_PREV`, the daemon emits the result HUD, plays the chime + bundled confirmation prompt, calls `deactivateAudioSessionLocked` (`NotifyOthersOnDeactivation`), waits 80 ms, and only then dispatches the URL or media command.

### Vietnamese Music Parser & Spoken-Number Normalization
- Added accented and unaccented longest-match-first music prefixes (`mở/phát/nghe/bật bài hát`, `ca khúc`, `bản nhạc`, `cho (tôi) nghe`, `mở/phát/bật cho tôi`, `mở giúp`, `tìm bài/nhạc`, `hát bài`, trailing `phát`/`nghe`), plus up to 3 passes of leading filler cleanup (`của`, `bài hát`, `bài`, `ca khúc`, `nhạc`, `ca sĩ`, `giúp tôi`, `cho tôi`).
- `cpvn_normalize_vn_spoken_numbers()` normalizes `linh`/`lẻ` hundreds, thousands, `trăm`/`rưỡi`/`mươi`/`mười` compounds, context-gated address numbers, and sub-address slash connectors (`xuyệt`/`xẹt`/`sẹt`/`gạch chéo` -> `/`) on `NAVIGATE` queries while preserving proper place names (`Hai Bà Trưng`, `Ba Đình`, `Ngã Tư Sở`, etc.).

---

## `v0.4.0` Architecture (Tier 1 Smart Vietnamese NLU & New Driving Commands)

### Multi-Stage Pure-C99 NLU (`core/vn_voice_core.{h,c}`)
- **Stage A (Leading Wrapper Stripping):** Up to 4 iterative passes removing wake words, polite lead-ins, and desire/request lead-ins while preserving `cho nghe ...`, `cho anh bài ...`, `cho anh về nhà`, and `cho anh tới ...`.
- **Stage B (Intent-Aware Trailing Stripping):** Strips conversational suffixes aggressively for exact commands, safely for `NAVIGATE` (protecting `Đông Anh`, `Ba Vì`), and minimally for music (protecting titles ending in `Đi`, `Cho Anh`, `Em`, `Anh`, plus trailing `trên/bằng/ở YouTube [Music]` platform overrides).
- **Stage C & D (Intent Rules & Content Extraction):** Adds `OPEN_APP`, `GO_HOME`, `VOLUME_UP`, `VOLUME_DOWN`, `VOLUME_MUTE`, `VOLUME_UNMUTE`, `VOLUME_SET` (0..100), `QUERY_TIME`, and `QUERY_DATE`; expands `NAV_STOP`, `MEDIA_*`, flexible/direction navigation prefixes, nearby POI queries, verb-less music starters, smart genre/mood preservation (`mở nhạc không lời` -> `nhạc không lời`), and fixes `cpvn_clean_music_query()` to preserve `cho tôi`/`cho anh` inside song titles.
- **Spoken-Number Expansion:** Adds chained slashes (`1 linh 5 xuyệt 2 xuyệt 3` -> `105/2/3`), `gạch chéo`/`xẹt`/`trên` -> `/`, compact hundreds (`một trăm mốt` -> `110`, `một trăm rưỡi` -> `150`), and administrative/road cues (`Quận một`, `Phường mười hai`, `Vành đai ba`, `Quốc lộ một A`, `số hai ba tư`, `ngõ hai bốn`), while protecting proper nouns.
- **Exclusion:** Phone call intents (`gọi ...`, `call ...`) are strictly excluded (`UNKNOWN`, no `tel://`).

### New IPC Bridges, Volume, Dynamic Time/Date & Prefs Customization
- `tweak/CarPlayVNVoiceProbe.m` adds atomic `O_NOFOLLOW` + Darwin notify `.ack` handlers for `com.hoan.carplayvnvoice.carplay_openapp` (including `__carbridge_ytm__`, `__carbridge_yt__`, `__auto_tpms__`) and `com.hoan.carplayvnvoice.carplay_gohome` (`CAREvent` type 1 `CPVNGoHome`).
- `daemon/CPVNVoiceEngine.m` adds empty-by-default `stt_replacements`, `place_aliases`, `app_aliases`, and `volume_step` (`0.05..0.50`, default `0.15`), runtime `AVSystemController` volume control after audio-session deactivation (saving `lastNonZeroVolume` for unmute), and offline Vietnamese `QUERY_TIME`/`QUERY_DATE` with dynamic HUD title + `AVSpeechSynthesizer` output.
- Bundles 17 matching `vi-VN-HoaiMyNeural` 24 kHz mono AAC `.m4a` clips (`open_app`, `go_home`, `volume_up`, `volume_down`, `volume_mute`, `volume_unmute`, `volume_set` added in `v0.4.0`).
