# Changelog

All notable changes to this project will be documented in this file.

## [0.5.2] - 2026-12-28

### Fixed
- **Auto-wake guard for missing YouTube Music CarPlay controller (`detail & 0x40 == 0`) (`daemon/CPVNVoiceEngine.m`):**
  - When `ytm_inprocess` returns `ok=1` without `CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT` (`0x40`, e.g. `detail=0x2c` when YTM runs in background without `OBS_CP_SET_ROOT`), the daemon now automatically wakes `com.google.ios.youtubemusic` **once** via `requestCarPlayOpenApp`, waits `1.0 s` for CarPlay controller attachment, re-dispatches `ytm_inprocess` with a fresh `seq` (`ytm_inprocess_carplay_wake reason=missing_0x40`, capped at 1 retry via `allowCarPlayWake:NO`), and returns smoothly to Split-Screen Dashboard after `0.9 s` settle when `keep_split_dashboard` is `YES`.
  - Widened cold-start wake Darwin-notify re-post interval from `0.35 s` to `0.60 s` (keeping `30 ms` ACK polling) to reduce redundant `YTM_OPENURL_INFLIGHT` / `YTM_OPENURL_DUP` (`0x80`) notification bursts observed during live `seq=3209` and `seq=8054` wakes.
- **5SE MediaRemote verify latency, loading grace & superseded-seq guard (`tweak/CarPlayVNVoiceProbe.m`):**
  - Tuned `YTM_VERIFY` from `1.8 s` to `2.5 s` and `YTM_VERIFY2` from `1.0 s` to `2.0 s` based on live iPhone 5SE background MediaRemote latency (where 8/11 switches fired premature retries at `1.8 s` and 3/4 `VERIFY2 changed=0` tracks actually succeeded before the next request).
  - Added a `1.5 s` `YTM_VERIFY_LOADING` grace re-check (`YTM_VERIFY_GRACE`) when playback is transitioning (`before_rate < 0.1 && after_rate > 0.5`, matching `seq=25097`/`25099`/`25100`/`25102`) or when `before_title`/`after_title` are both empty while `after_rate > 0.5`, avoiding redundant `YTM_RETRY_PLAIN` calls that race an in-progress track load.
  - Guarded `YTM_VERIFY`, `YTM_VERIFY_GRACE`, and `YTM_VERIFY2` with `gYTMLastHandledSeq != seq` (`YTM_VERIFY_SUPERSEDED`) so delayed retries/force-play for an older track never overwrite a newer request.
- **`CARPLAY_GODASH_FOLLOWUP` unnecessary page reset (`tweak/CarPlayVNVoiceProbe.m`):**
  - On iOS 15.8.8, Split-Screen Dashboard reports `page=100` with `_onDashboardPage == YES` (`onDash=1`). The `0.35 s` follow-up now checks `(hasOnDash2 && onDash2) || (hasP2 && p2 == 100)` and logs `switched=none_already_dash` instead of calling `setCurrentPageIndex:0`.

### Tests
- Added `test_v052_ytm_ack_detail_guards()` in `tests/test_vn_voice_core.c` covering live ACK detail bitmasks (`0x2c`, `0x6c`, `0xe9`, `0x49`) and updated `tests/check.sh` invariants for `v0.5.2`, `missing_0x40` wake guard, `none_already_dash`, `core/cpvn_ytm_ipc.h` immutability, zero `tel://`/`INTENT_CALL`, and zero `valueForKey`.

## [0.5.1] - 2026-12-28

### Fixed
- **YouTube Music in-process track switching (`tweak/CarPlayVNVoiceProbe.m`, `daemon/CPVNVoiceEngine.m`):**
  - Switched primary URL when `prefer_ytm` is set (and daemon fallback URL) to plain `youtubemusic://music.youtube.com/watch?v=VIDEOID` without `&list=RDAMVM`, fixing the iOS 15.8.8 + YouTubeMusic 8.21.3 bug where `&list=RDAMVM` returned `ret=1` without changing the playing track.
  - Added in-bridge cold-start retry (`1.2 s` non-blocking `dispatch_after`, protected by `gYTMInFlightSeq` so daemon `350 ms` re-posts do not overlap) when `application:openURL:options:` returns `NO` during app launch / empty `before_title`, avoiding premature full-screen fallback.
  - Hardened `YTM_VERIFY` `changed` check: when `before_title` is non-empty, only non-empty **different** `after_title` counts as `changed=1` (never a `before_rate 0->1` resume of the same song); when `before_title` is empty, accept non-empty `after_title` or `after_rate > 0.5`.
  - Removed the `primaryWasApplink` gate so unchanged playback after `1.8 s` always retries plain `youtubemusic://music.youtube.com/watch?v=VIDEOID` once, re-verifies after `1.0 s`, and invokes `MRMediaRemoteSendCommand(kMRPlay)` if still paused (`force_play`).
  - Suppressed `AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation` right before `PLAY_YTMUSIC`/`PLAY_YOUTUBE` dispatch (restoring with `YES` on dispatch failure or non-track-switching intents) so the old track does not resume right as the new track opens.
  - Persisted `recentYTMByQuery` / `recentYTMQueryOrder` atomically to `/var/jb/tmp/carplay-vn-voice-recent-ytm.json` across daemon restarts and CLI `exec` invocations, and wrote `daemon_state` (`status=daemon_started`) immediately at daemon startup.
- **Natural Vietnamese music NLU (`core/vn_voice_core.c`):**
  - Added prefixes for `chuyển sang nhạc/bài/bản`, `đổi sang nhạc/bài/bản`, `chuyển qua`, `đổi qua`, `chuyển nhạc`, `đổi nhạc`, `sang nhạc`, `qua nhạc`, `chơi nhạc/bài/bài hát/ca khúc/bản nhạc`, `kiếm nhạc/bài/bài hát`.
  - Added `chuyển/đổi sang/bài khác` to `MEDIA_NEXT`, and bare `mở nhạc` / `phát nhạc` / `nghe nhạc` plus `bật/mở/phát nhạc lên` to `MEDIA_PLAY` (so bare commands + `đi`/`lên` resume media while genre/song commands route to `PLAY_YTMUSIC` and song titles containing `đi` stay intact).
- **iOS 15.8.8 CarPlay Dashboard detection (`tweak/CarPlayVNVoiceProbe.m`):**
  - Recognized `activeBundleIdentifier == "com.apple.CarPlay.dashboard"` (with `page=100` or `pageType=1`) as already on Dashboard (`code=2`, `reason=already_dashboard`) without firing `CAREvent(type=1)` and accidentally toggling to Icon Grid (`page=101`).

### Changed
- **Navigation stays full-screen by default (`daemon/CPVNVoiceEngine.{h,m}`):**
  - Added `nav_return_to_split_dashboard` (BOOL, default `NO`, exposed in config, `status`, and `probe` JSON). Auto-return to Split-Screen Dashboard after `NAVIGATE` now fires only when both `keep_split_dashboard` and `nav_return_to_split_dashboard` are `YES`, allowing drivers to tap Start / confirm route in Google Maps. Music playback still skips `carplay_focus` when `keep_split_dashboard` is `YES`.
- **Compact Aero Mic Glass floating bubble — 2/3 diameter (`tweak/CarPlayVNVoiceProbe.m`):**
  - Shrunk disc diameter from `50 pt` to `34 pt` inside a `44×44 pt` window (`5 pt` halo margin), cleanly scaling the `CAShapeLayer` microphone vector, rim (`1.05 pt`), inner highlight arc, Soul Red halo, Cyan/Red soundwave arcs, amber spinner, and status dot (`BUBBLE_ATTACH` reports `win=44x44 disc=34`).

## [0.5.0] - 2026-12-28

### Added
- **Floating Voice Bubble — Option 2: Aero Mic Glass (`tweak/CarPlayVNVoiceProbe.m`):**
  - Added a strictly compact `58×58 pt` floating window (`CPVNBubbleWindow` + `CPVNBubbleController`) hosting a `50×50 pt` smoked-glass circular disc centered at `(4, 4)` (`UIBlurEffectStyleSystemUltraThinMaterialDark` + `rgba(18,22,30,0.68)` tint, satin silver rim `rgba(218,224,234,0.45)`, inner top highlight arc, pure `CAShapeLayer` white `#F5F7FA` microphone vector — zero PNG assets) at `hudWindowLevel - 2.0`.
  - Supports full visual state transitions synced with the daemon HUD stream and optimistic local tap (`3.5 s` timeout): **Idle** (dims to `50%` alpha after `4.0 s`), **Listening** (pulsing Soul Red `#D91E36` outer halo + Cyan `#00D4FF` / Soul Red soundwave arcs + glowing red capsule pip), **Processing** (rotating amber/silver `#FFB020` arc), **Result** (`#22C55E` flash `1.2 s`), and **Error** (`#F97316` flash `1.2 s`).
  - Compact `58×58 pt` bounds guarantee all touches outside pass natively to CarPlay maps/cards/dock; `_canBecomeKeyWindow = NO` and `canBecomeFocused = NO` prevent trapping the Mazda CX-5 rotary commander.
  - Gestures: **Tap** (`0.88×` spring bounce) starts voice control with optimistic listening (or cancels immediately via `com.hoan.carplayvnvoice.cancel` when listening/processing), **Pan/Drag** uses scene-space coordinates clamped inside `statusBarInsets`-safe usable bounds (`6 pt` dock padding), magnetically snaps to nearest left/right edge (`4 pt` inset), and persists `{edge, y_ratio}` atomically (`com.hoan.carplayvnvoice.bubble.json` with `/var/jb/tmp/carplay-vn-voice-bubble-pos.json` fallback; default right edge `y_ratio=0.42`), **Long-press (`0.65 s`)** flashes white rim and jumps straight to Split-Screen Dashboard.
  - Auto-attaches at `1.5 s / 3.5 s / 6.0 s` + scene activation + HUD notify, controlled dynamically via `floating_bubble_enabled` (default `YES`), cleanly tearing down when disabled. Logged as `BUBBLE_ATTACH`, `BUBBLE_TAP`, `BUBBLE_MOVE`, `BUBBLE_LONGPRESS`.
- **Safe Auto-Return to Split-Screen Dashboard (`daemon/CPVNVoiceEngine.{h,m}`, `daemon/main.m`, `tweak/CarPlayVNVoiceProbe.m`):**
  - Added `carplay_godashboard` Darwin-notify bridge (`com.hoan.carplayvnvoice.carplay_godashboard` + `.ack`, atomic `O_NOFOLLOW`) and `carplay-vn-voice-ctl godashboard` CLI command.
  - Added guarded `cpvn_execute_go_dashboard()` that checks `activeApplication`, `rootViewController`/`homeViewController` state, `isShowingDashboard`, and `currentPageIndex` via runtime type-checked `objc_msgSend` (`respondsToSelector:` + `@try/@catch`), returns `code=2` (`already_dashboard`) without toggling when already on Split Dashboard, prefers explicit non-toggling dashboard/page-0 selectors, refuses blind toggling from an icon grid without a direct API, and falls back to `takeScreenForClient:` + `CAREvent(type=1)` only when appropriate.
  - Automatically schedules `carplay_godashboard` after successful `NAVIGATE` dispatch via `carplay_dashboard` when `keep_split_dashboard` is `YES` (delay `split_dashboard_nav_delay_sec`, default `2.2 s`, clamped `0.8..6.0 s`); cancels pending timer on new trigger, cancel, or daemon shutdown.
  - Exposed `floating_bubble_enabled` and `split_dashboard_nav_delay_sec` in config, `status`, and `probe` JSON.

## [0.4.2] - 2026-12-28

### Added
- **Genre/mood/mix detection and multi-result extraction (`core/vn_voice_core.h`, `core/vn_voice_core.c`):**
  - Added `cpvn_is_genre_mix_query()` with expanded Vietnamese/English genre, mood, and mix/collection tables (`nhạc remix`, `nhạc trữ tình`, `nhạc bolero`, `nhạc trẻ`, `nhạc trịnh`, `liên khúc`, `tuyển tập`, `nonstop`, etc.).
  - Added `cpvn_extract_video_ids()` returning up to `max_ids` distinct valid 11-char YouTube video IDs; `cpvn_extract_first_video_id()` now delegates to it.
- **Anti-repeat rotation & genre-aware InnerTube lookup (`daemon/CPVNVoiceEngine.m`):**
  - Added `lookupVideoIdsForQuery:songsOnly:maxCount:` and LRU per-query anti-repeat rotation (last 8 recent IDs per query, 32 tracked queries) logging `genre_mix=1 pool_count=N picked_idx=K`.
  - Genre/mix queries search unfiltered (`songs_only=0`) first for up to 8 distinct mixes/compilations; specific song/artist queries keep `songs_only=1` first and pick top match #1.
- **Split-dashboard preservation (`daemon/CPVNVoiceEngine.h`, `daemon/CPVNVoiceEngine.m`):**
  - Added `keep_split_dashboard` config flag (default `YES`) skipping CarPlay full-screen focus switching after YouTube Music playback starts (logs `carplay_focus skipped=keep_split_dashboard`).
- **Read-only `CarPlay.app` diagnostics for v0.5.0 prep (`tweak/CarPlayVNVoiceProbe.m`):**
  - Added one-shot bounded read-only `CARPLAY_DASH_API` method probe (~2.5s after init inside `gIsCarPlayApp`, max 45 matching methods across 6 CarPlay dashboard classes, ZERO hooks/mutation).
  - Extended `carplay_dump` JSON report with read-only `diagnostics` (dashboard/env classes, scene activation state, screen bounds/nativeBounds/scale, right-hand-drive flags, scene windows, bounded view-controller tree, and key CarPlay layout class presence) plus a concise `CARPLAY_DUMP_DIAG` probe log line.

### Changed
- **Prefer `youtubemusic://` without `feature=applinks` (`daemon/CPVNVoiceEngine.m`, `tweak/CarPlayVNVoiceProbe.m`):**
  - Daemon now sends `CPVN_YTM_FLAG_PREFER_YTM_SCHEME` (`flags=0x0F`) and builds `youtubemusic://` URLs ahead of `vnd.youtube.music://`.
  - In-process bridge uses `youtubemusic://music.youtube.com/watch?v=VIDEOID&list=RDAMVMVIDEOID` (no `feature=applinks`) when bit 1 is set, falling back to plain `youtubemusic://music.youtube.com/watch?v=VIDEOID` if title is unchanged after `1.8s` (keeps existing `vnd.youtube.music://` path when bit 1 is 0).

### Fixed
- **Cold-start `YTM_BRIDGE` race (`tweak/CarPlayVNVoiceProbe.m`, `daemon/CPVNVoiceEngine.m`):**
  - Registered Darwin-notify tokens and `CPVN_NOTIFY_YTM_OPENURL` listener immediately on main queue in the YouTube Music constructor (before installing hooks); hooks install at `0.15s` with `delta_ms` timing logs.
  - Gated the 5-class YTM ObjC introspection behind opt-in flag (`CPVN_YTM_INTROSPECT=1` or `/var/jb/tmp/carplay-vn-voice-ytm-introspect` / temp flag file); default OFF in v0.4.2.
  - Added cold-start delegate wait (`attempt < 10`, `0.20s` interval) without poisoning `gYTMLastHandledSeq` when `UIApplication.delegate` is not yet ready.
  - Shortened daemon initial wait (`1.2s` -> `0.9s`) and expanded cold-start post-wake retry window from `3.0s` to `7.0s` (re-posting every `350ms`).

## [0.4.1] - 2026-12-27

### Added
- **In-process YouTube Music Darwin-notify IPC header (`core/cpvn_ytm_ipc.h`):**
  - Pure-C99 header packing 11-char `[A-Za-z0-9_-]` video IDs, 16-bit non-zero sequence numbers (duplicated across `hi`/`lo` for torn-read protection), and 8-bit dispatch flags into `notify_set_state`/`notify_get_state` words.
  - Packed 64-bit ACK payload with `seq`, `status` (`1=ok`, `2=no`, `3=err`), `method_code`, and `detail_flags`.
- **Sandbox-safe YouTube Music bridge (`tweak/CarPlayVNVoiceProbe.m`, `tweak/CarPlayVNVoiceProbe.plist`):**
  - Added `com.google.ios.youtubemusic` to `Filter.Bundles` with strict runtime isolation: never accesses `/var/jb/tmp`, never loads `SiriActivation`, and never hooks Siri/SpringBoard/CarPlay.
  - Logs strictly to `NSTemporaryDirectory()/carplay-vn-voice-ytm.log` with 256 KB rotation.
  - Bounded (`<= 80` methods) one-time ObjC runtime introspection for `YTMAppDelegate`, `YTMSceneDelegate`, `YTMCarPlaySceneDelegate`, `YTMCarPlayContentController`, and `YTMDeepLinkController`.
  - Observe-only passthrough hooks on `YTMAppDelegate -application:openURL:options:`, `YTMSceneDelegate -scene:openURLContexts:`, and `YTMCarPlayContentController -setRootTemplateForCarPlay:` (captures weak controller reference).
  - Darwin-notify listener `com.hoan.carplayvnvoice.ytm_openurl` on main queue: invokes delegate `application:openURL:options:` directly in-process (bypassing locked FrontBoard/CarBridge drops) with primary AppLink and optional `youtubemusic://` / `https://` fallbacks, posts immediate ACK, and runs a 1.8 s `MPNowPlayingInfoCenter` verification with optional `MRMediaRemoteSendCommand(0, NULL)` resume, secondary plain URL retry, and guarded `playMediaItemID:withCompletion:` fallback.
- **Daemon `ytm_inprocess` default route (`daemon/CPVNVoiceEngine.{h,m}`):**
  - Added `ytm_route_mode = ytm_inprocess` as default while preserving `carbridge`, `carbridge_dual`, `phone_only`, and `carplay_native`.
  - Polls `ytm_openurl.ack` up to 1.2 s (30 ms intervals), wakes `com.google.ios.youtubemusic` via CarPlay open-app bridge (or phone dispatch fallback) with 3.0 s / 500 ms retry on cold start, optionally focuses CarBridge portal after 250 ms, and falls back cleanly to `carbridge_dual` on failure.
- **Unit tests (`tests/test_vn_voice_core.c`):** Added full C99 test coverage for `cpvn_ytm_ipc.h` pack/unpack, valid alphabet, invalid length/chars, `seq=0`, torn-read mismatch, buffer bounds, and ACK helpers.

### Compatibility
- SpringBoard and CarPlay bridges remain 100% backward-compatible with v0.4.0 (no `sbreload` required).
- Phone call exclusion remains strictly intact (zero `tel://` / `INTENT_CALL`).

## [0.4.0] - 2026-12-26

### Added
- **Tier 1 smart Vietnamese NLU (`core/vn_voice_core.h`, `core/vn_voice_core.c`):**
  - Pure-C99 zero-allocation multi-stage parsing preserving UTF-8 diacritics and query casing.
  - Stage A iterative leading conversational/polite/desire wrapper stripping (up to 4 passes: wake words, polite lead-ins, desire/request lead-ins, while preserving `cho nghe ...` / `cho anh bài ...` / `cho anh về nhà` / `cho anh tới ...`).
  - Stage B intent-aware trailing politeness stripping (aggressive for exact commands, safe for navigation preserving `Đông Anh` / `Ba Vì`, minimal for music preserving real Vietnamese song titles such as `Chạy Ngay Đi`, `Hãy Trao Cho Anh`, `Về Đây Nghe Em`, `Nắm Lấy Tay Anh`, plus trailing platform overrides `trên/bằng/ở YouTube [Music]`).
  - Stage C/D expanded exact & flexible command rules: `OPEN_APP`, `GO_HOME`, `VOLUME_UP`, `VOLUME_DOWN`, `VOLUME_MUTE`, `VOLUME_UNMUTE`, `VOLUME_SET` (0..100 digits/spoken numbers/keywords), `QUERY_TIME`, `QUERY_DATE`, expanded `NAV_STOP` and `MEDIA_*`, flexible preposition-optional & direction navigation prefixes, nearby POI navigation (`tìm cây xăng gần đây`, `đổ xăng gần đây` -> `cây xăng gần đây`, etc.), verb-less music starters (`bài`, `nhạc`, `liên khúc`, `tuyển tập`, `album`, `playlist`), and smart genre/mood preservation (`mở nhạc không lời` -> `nhạc không lời`, `mở nhạc trẻ` -> `nhạc trẻ`, artist queries stay clean).
  - Expanded `cpvn_normalize_vn_spoken_numbers()` with chained sub-address slashes (`1 linh 5 xuyệt 2 xuyệt 3` -> `105/2/3`, `gạch chéo`/`xẹt`/`trên` -> `/`), compact hundreds (`một trăm mốt` -> `110`, `một trăm rưỡi` -> `150`), and administrative/road cues (`Quận một`, `Phường mười hai`, `Vành đai ba`, `Quốc lộ một A`, `số hai ba tư`, `ngõ hai bốn`), preserving proper place names.
  - Phone call intents remain strictly excluded (`gọi ...` stays `UNKNOWN`, zero `tel://` schemes).
- **Daemon customization, new intent executors, and CLI (`daemon/CPVNVoiceEngine.{h,m}`, `daemon/main.m`):**
  - Optional empty-by-default prefs dictionaries (`stt_replacements`, `place_aliases`, `app_aliases`) and `volume_step` (`0.05..0.50`, default `0.15`).
  - `OPEN_APP` resolution with `app_aliases` override, CarPlay `CARPLAY_OPENAPP` dispatch (including `__carbridge_ytm__`, `__carbridge_yt__`, `__auto_tpms__`), and `LSApplicationWorkspace` fallback.
  - `GO_HOME` via `CARPLAY_GOHOME` (`CARDashboard` `CAREvent` type 1 `CPVNGoHome`).
  - `VOLUME_*` via runtime-loaded `AVSystemController` (`MediaExperience.framework` fallback `Celestial.framework`) with deferred audio-session release ordering and `lastNonZeroVolume` restore for unmute.
  - Offline Vietnamese `QUERY_TIME` / `QUERY_DATE` with dynamic HUD title and `AVSpeechSynthesizer` speech output.
  - `carplay-vn-voice-ctl exec --dry-run <phrase>` reporting `intent`, `query`, `alias_applied`, and resolved target.
- **CarPlay tweak IPC (`tweak/CarPlayVNVoiceProbe.m`):**
  - Added atomic `O_NOFOLLOW` + Darwin notify `.ack` handlers for `CARPLAY_OPENAPP` and `CARPLAY_GOHOME`.
- **Bundled Vietnamese neural voice clips:**
  - Added 7 matching `vi-VN-HoaiMyNeural` 24 kHz mono AAC `.m4a` clips (17 total): `open_app`, `go_home`, `volume_up`, `volume_down`, `volume_mute`, `volume_unmute`, `volume_set`.

### Fixed
- Fixed `cpvn_clean_music_query()` so `cho tôi` / `cho anh` inside song titles (`mở bài Cho Tôi Xin Một Vé Đi Tuổi Thơ`) is preserved instead of stripped.

## [0.3.2] - 2026-12-26

### Fixed
- **YouTube Music / YouTube official iOS AppLink URLs with radio queue (`core/vn_voice_core.c`, `daemon/CPVNVoiceEngine.m`):**
  - Updated `cpvn_build_ytm_watch_url()` to emit `youtubemusic://music.youtube.com/watch?v=<id>` (fixing missing `music.youtube.com` host).
  - Added `cpvn_build_ytm_applink_url()` emitting `vnd.youtube.music://music.youtube.com/watch?v=<id>&list=RDAMVM<id>&feature=applinks` (fallback to `youtubemusic://` when `vnd.youtube.music` is unavailable, optional radio queue) and `cpvn_build_yt_applink_url()` emitting `vnd.youtube://www.youtube.com/watch?v=<id>&feature=applinks` (fallback `youtube://watch?v=<id>`).
  - Allowed `vnd.youtube.music://` and `vnd.youtube://` in both daemon and tweak URL allowlists, probe/dump handlers, and logged non-PII `ytm_resolved video_id=<id> scheme=<scheme> radio=<0|1>`.
- **Locked-iPhone CarBridge URL delivery (`tweak/CarPlayVNVoiceProbe.m`, `daemon/CPVNVoiceEngine.m`):**
  - Extracted shared `cpvn_resolve_carbridge_target()` with strict CarBridge priority (including direct `CBBridged` stock lookup and `vnd.youtube.music`/`vnd.youtube` mapping, never launching the unbridged stock native CarPlay template).
  - Added `preferredBundle` sentinel `__carbridge__` to `CARPLAY_OPENURL` so CarPlay launches the CarBridge-bridged target directly with `CARActivationSettingURL = url` via `CARDashboard handleEvent:` even while the iPhone is locked.
  - Updated `carbridge` routing order: explicit `ytm_carbridge_bundle_id` -> `CARPLAY_OPENURL` with `__carbridge__` -> fallback `dispatchURLOnPhone` + `CARPLAY_FOCUS`. Added optional `ytm_route_mode` `carbridge_dual`.
- **Audio session interruption race (`daemon/CPVNVoiceEngine.m`):**
  - Split intent execution into `prepareUtterance:outIntent:outDeferAudio:outQuery:` and `dispatchPreparedResult:intent:` (preserving `executeUtterance:dryRun:`).
  - For `PLAY_YTMUSIC`, `PLAY_YOUTUBE`, `MEDIA_PLAY`, `MEDIA_NEXT`, and `MEDIA_PREV`, emit result HUD, play chime + bundled confirmation prompt FIRST, then call `deactivateAudioSessionLocked` (`NotifyOthersOnDeactivation`) + 80 ms settle wait BEFORE dispatching the URL or media command.
- **Vietnamese music command parser gaps (`core/vn_voice_core.c`):**
  - Added natural accented and unaccented longest-match-first music prefixes (`mở bài hát`, `phát bài hát`, `nghe bài hát`, `bật bài hát`, `ca khúc`, `bản nhạc`, `cho tôi nghe`, `cho nghe`, `mở cho tôi`, `mở giúp`, `phát cho tôi`, `bật cho tôi`, `tìm bài/nhạc`, `hát bài`, and unambiguous trailing `phát`/`nghe` prefixes while keeping bare `mở` excluded and exact media controls intact).
  - Added leading filler cleanup (`của`, `bài hát`, `bài`, `ca khúc`, `nhạc`, `ca sĩ`, `giúp tôi`, `cho tôi`, up to 3 passes, non-empty remainder only, preserving trailing words).

### Added
- **Vietnamese spoken-number normalization for navigation queries (`core/vn_voice_core.c`):**
  - Added `cpvn_normalize_vn_spoken_numbers()` (called on `NAVIGATE` queries inside `cpvn_parse_command()`), preserving UTF-8 diacritics and capitalization.
  - Handles unambiguous `linh`/`lẻ` hundreds (`1 linh 5`, `một lẻ năm` -> `105`), thousands (`2 nghìn linh 5` -> `2005`, `một nghìn hai trăm linh năm` -> `1205`), `trăm`/`rưỡi`/`mươi`/`mười` compounds, context-gated compact numbers after address/road keywords (`số`, `ngõ`, `ngách`, `hẻm`, `kiệt`, `lô`, `tổ`, `tầng`, `phòng`, `km`, `quốc lộ`, `tỉnh lộ`, `ql`, `tl`), and sub-address slash connectors (`xuyệt`/`xẹt`/`sẹt`/`gạch chéo` -> `/`), while leaving proper place names (`Hai Bà Trưng`, `Ba Đình`, `Ngã Tư Sở`, `Bảy Hiền`, `Chín Nghĩa`, `Năm Căn`, `Bốn Mùa`, `Quận 1`) untouched.

## [0.3.1] - 2026-12-25

### Fixed
- **Stopped unwanted Voice VN activation on CarPlay startup and CarPlay Home button (`buttonIdentifier=5`):**
  - Added `intercept_carplay_btn5` preference (default `false`) alongside `intercept_carplay_btn6` (default `true`), and changed default `intercept_short_press` from `true` to `false` (keeping `intercept_long_press = true`).
  - Updated `cpvn_matches_carplay_button()` so `btn=5` requires `intercept_carplay_btn5 == YES` and `btn=6` matches when `intercept_carplay_btn6 == YES && (intercept_long_press || intercept_short_press)`.
  - Fixed `hk_SAS_btnUp` in SpringBoard so `btn=5` only matches and posts a trigger when `intercept_carplay_btn5 && intercept_short_press` are both `YES`, leaving short taps on `btn=5` 100% native pass-through (`hk_SAS_btnDown`, `prewarm`, `cancelPrewarm`, and `_shouldReject` also pass `btn=5` through when `intercept_carplay_btn5 == NO`).
  - Added `carplay_startup_grace_sec` preference (default `5.0`, range `0.0..60.0`): `CarPlay.app` records `CLOCK_UPTIME_RAW` ms into Darwin notify state `com.hoan.carplayvnvoice.carplay_init_ts` at the end of `cpvn_install_tweak()`, and both `CarPlay.app` and `SpringBoard` suppress posting voice triggers during the grace window (logging `grace_skip=1`).
  - Logged `btn5=%d btn6=%d grace=%.1f` in tweak `INIT` line and exposed `intercept_carplay_btn5` and `carplay_startup_grace_sec` in daemon `CPVNConfig`, `status` JSON, and `probe` JSON.
- **Fixed CarBridge YouTube Music focus & `dump-carplay` full app enumeration:**
  - Updated `cpvn_scan_carbridge_plists()` to scan both `/var/mobile/Library/Preferences` and `/var/jb/var/mobile/Library/Preferences` (finding `com.leftyfl1p.carbridge13.plist`).
  - Added `cpvn_app_info_is_cb_bridged()`, `cpvn_app_info_bundle_id()`, `cpvn_app_info_display_name()`, and `cpvn_all_installed_carplay_apps()` helpers using safe runtime selectors (`CBBridged`, `bundleIdentifier`, `displayName`, `allInstalledApplications`).
  - Upgraded `dump-carplay` to enumerate both `CARDashboard.identifierToAppInfoMap` (`source=scene_map`) and `sharedApplicationLibrary.allInstalledApplications` (`source=app_lib`, sorted by `bundle_id`), adding `cb_bridged`, `source`, and `app_lib_count`.
  - Upgraded `CARPLAY_FOCUS` resolution via `appLib` + `idMap` with strict priority: explicit `ytm_carbridge_bundle_id` -> `com.leftyfl1p.carbridge13.link.<stockId>` -> `allInstalledApplications` CarBridge suffix or `CBBridged` stock match -> non-stock URL handler -> explicit `carbridge_portal_bundle_id` -> auto-detected CarBridge Portal (`com.leftyfl1p.carbridge13` first, excluding `.link.`) -> stock bundle only if `!hasDecl && inPlist`.
- **Widened bundled voice clip playback timeout margin:**
  - Updated `playBundledVoiceKey:maxWaitSec:` wait duration cushion from `duration + 0.4s` (capped at `2.8s`) to `duration + 1.4s` clamped to `[2.0, 4.5]` seconds to prevent `voice_clip_timeout` during CarAudio wake-up.

## [0.3.0] - 2026-12-25

### Added
- **CarPlay Voice HUD overlay** (`tweak/CarPlayVNVoiceProbe.m` + `daemon/CPVNVoiceEngine.m`):
  - Passive non-key `CPVNHudWindow` (`_canBecomeKeyWindow -> NO`, `canBecomeFocused -> NO`, `hitTest:withEvent: -> nil`, never `makeKeyAndVisible`) attached to `CARDashboard.windowScene`, positioned above `statusBarWindow` and `notificationWindow` (clamped `<= 2500.0`), respecting `statusBarInsets` on left- or right-hand drive layouts.
  - Compact dark frosted-glass floating pill (`UIBlurEffectStyleSystemChromeMaterialDark`, `cornerRadius = 18`, 1.5 pt phase-colored border: cyan listening / amber processing / green result / coral error) with 4 animated audio-level waveform bars during listening, Vietnamese title/subtitle labels, 0.18s slide/fade-in and 0.22s fade-out, `seq`-keyed auto-hide, and 15-second hard safety auto-hide.
  - Atomic JSON IPC (`/var/jb/tmp/carplay-vn-voice-hud.json`, `0644`, max 4096 bytes, `O_NOFOLLOW` read) + Darwin notification `com.hoan.carplayvnvoice.hud`, emitting listening, live throttled (~120 ms) mic RMS levels, live partial transcripts, processing, result, error, and hide events.
  - New `carplay-vn-voice-ctl hud-test [phase] [title] [subtitle]` CLI command.
- **Bundled Vietnamese neural voice prompts + system TTS fallback:**
  - 10 pre-rendered `vi-VN-HoaiMyNeural` AAC mono 24 kHz clips bundled at `/var/jb/Library/Application Support/CarPlayVNVoice/voices/` (`nav_start`, `nav_stop`, `music_start`, `media_pause`, `media_play`, `media_next`, `media_prev`, `no_speech`, `unknown_cmd`, `not_found`).
  - Synchronous bounded `AVAudioPlayer` playback (`AVAudioPlayerDelegate` + `dispatch_semaphore_t`, max wait `2.8s`) wired into session completion for both success intents and `no_speech` / `unknown_intent` / `video_not_found` errors.
  - Configurable `voice_prompt_mode` (`bundled_first` default, `system_first`, `bundled_only`, `system_only`, `off`) and `hud_enabled` (default `true`).
- **YouTube Music CarBridge routing & CarPlay app dump diagnostic:**
  - Configurable `ytm_route_mode` (`carbridge` default, `phone_only`, `carplay_native`), `ytm_carbridge_bundle_id`, `carbridge_portal_bundle_id`, and `ytm_open_carbridge_portal` (default `true`).
  - In `carbridge` mode, `youtubemusic://` / `youtube://` launches the full jailbroken app on iPhone (unless `ytm_carbridge_bundle_id` overrides directly), then posts `com.hoan.carplayvnvoice.carplay_focus` (`.ack`) so `CarPlay.app` brings the CarBridge-bridged app or Portal forward without triggering the stock native CarPlay audio template. Google Maps (`comgooglemaps://`) and Apple Maps (`maps://`) stay 100% native `CARDashboard` first.
  - New read-only `carplay-vn-voice-ctl dump-carplay` CLI command (`com.hoan.carplayvnvoice.carplay_dump` / `.ack` -> `/var/jb/tmp/carplay-vn-voice-carplay-apps.json`) dumping dashboard geometry, `statusBarInsets`, window levels, `identifierToAppInfoMap` flags, URL handlers, and detected CarBridge plist keys.
  - Extended `probe` JSON with `bundled_voices_dir`, `bundled_voices_count`, `voice_prompt_mode`, `hud_enabled`, and `ytm_route_mode`.
- **Packaging & CI:** Added `QuartzCore` to `tweak/Makefile`, staging chmod rules for the `voices/` directory and `.m4a` clips in root `Makefile`, and `.github/workflows/build.yml` `verify-deb` checks asserting all 10 voice clips are present.

## [0.2.3] - 2026-12-24

### Fixed
- Fixed `CARApplication` `-sharedApplicationLibrary` lookup in `CarPlayVNVoiceProbe` for iOS 15.8.8 `CarPlay.app` (class `CARApplicationLibrary` does not exist; `-sharedApplicationLibrary` is an instance method on `[UIApplication sharedApplication]` returning the `FBSApplicationLibrary` configured with `CARApplicationInfo`), keeping class lookup only as a future-iOS fallback.
- Added `CARDashboard -identifierToAppInfoMap` `NSDictionary` fallback for resolving `CARApplicationInfo` before validating `policyForApplicationInfo:` and `canDisplayOnCarScreen`, and logged `app_lib_src=app|map` on `CARPLAY_OPENURL ok=1`.

## [0.2.2] - 2026-12-24

### Fixed
- Eliminated double-trigger self-cancellation across CarPlay and SpringBoard by adding cross-process debounce state (`com.hoan.carplayvnvoice.trigger.ts` via `CLOCK_UPTIME_RAW` milliseconds), capturing trigger arrival time on a dedicated lightweight serial `triggerIngressQueue`, ignoring triggers during `starting`/`processing`, and requiring `>= 1.2s` elapsed listening time (plus debounce) before allowing toggle-cancel.
- Added native CarPlay `CARDashboard` URL delivery bridge (`com.hoan.carplayvnvoice.carplay_openurl` / `.ack`) using verified iOS 15.8.8 `CarPlay.app` APIs (`_currentDashboard`/`displayManager`, `CARApplicationLibrary`, `policyForApplicationInfo:` + `canDisplayOnCarScreen`, `CARApplicationLaunchInfo` with `CARActivationSettingURL`, `CAREvent` type `4`, optional `takeScreenForClient:reason:`) with allowlisted `comgooglemaps://`, `maps://`, `youtubemusic://`, and `youtube://` and automatic fallback to `direct_workspace` / SpringBoard bridge.
- Fixed `audio_deactivate_err code=560030580` (`AVAudioSessionErrorCodeIsBusy`) and CarAudio speaker routing by detecting `CarAudio`/`BluetoothHFP` before setting `PlayAndRecord` (only enabling `DefaultToSpeaker` when neither is present), stopping/clearing `AVAudioPlayer` before installing the mic tap and during teardown, resetting `AVAudioEngine`, switching to `Playback` (`DuckOthers`) for post-capture chimes/TTS, waiting for Vietnamese TTS via `AVSpeechSynthesizerDelegate` (capped at `2.2s`), and retrying `setActive:NO` once after `150ms` on code `560030580`.
- Added `com.apple.private.memorystatus` entitlement and runtime `memorystatus_control(MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT, getpid(), 48, NULL, 0)` call in `carplay-vn-voiced --daemon` so Jetsam memory limit actually rises to `48` MB on iOS 15 Dopamine.

### Added
- `carplay-vn-voice-ctl test-openurl <url>` CLI subcommand for testing allowlisted CarPlay/fallback URL delivery.

## [0.2.1] - 2026-12-24

### Fixed
- Full SpringBoard `SiriActivationService` suppression for CarPlay steering-wheel button IDs `5` (short/steering) and `6` (CarPlay long-press), hooking all 10 verified iOS 15.8.8 selectors (`_shouldRejectActivationWithButtonIdentifier:activationAssertions:`, `prewarmFromButtonIdentifier:longPressInterval:`, `cancelPrewarmFromButtonIdentifier:`, `buttonDownFromButtonIdentifier:timestamp:context:`, `buttonUpFromButtonIdentifier:deviceIdentifier:timestamp:context:`, `buttonLongPressFromButtonIdentifier:context:`, `buttonTapFromButtonIdentifier:`, `activationRequestFromButtonIdentifier:context:`, `handleActivationRequest:`, `handleActivationRequest:systemState:`). Button IDs `1`–`4` (Home/Side/Headset Siri) remain untouched.
- Treated `com.apple.CarPlayApp` as CarPlay-active inside `CarPlayVNVoiceProbe` so early `CARSessionStatus` async startup no longer skips suppression.
- Added `application-identifier`, `com.apple.assistant.dictation.prerecorded`, `com.apple.assistant.client`, and `com.apple.developer.siri` entitlements to `daemon/entitlements.plist` to resolve `assistantd` `kAFAssistantErrorDomain` code `1700` rejection (and verified them in CI).
- Raised LaunchDaemon jetsam limit by adding `POSIXSpawnType = Interactive` and `JetsamProperties` (`JetsamPriority = 10`, `JetsamMemoryLimit = 48` MB).

### Added
- Configurable `intercept_carplay_btn6` preference (default `true`) in tweak, daemon config, and `status` JSON.
- Sanitized `speech_error` logging (`domain`, `code`, truncated single-line `desc`, optional `NSUnderlyingErrorKey` domain/code; never transcript text).
- Silent `carplay-vn-voice-ctl test-stt` CLI check (1.0 s zero-frame 16 kHz mono buffer, never touches `AVAudioSession`, never plays audio).

## [0.2.0] - 2026-12-24

### Added
- Active CX-5 CarPlay steering-wheel interception in `tweak/CarPlayVNVoiceProbe.m` (keeping the exact `CarPlayVNVoiceProbe.dylib` name and `com.apple.springboard` + `com.apple.CarPlayApp` filter plist for clean in-place upgrade over `v0.1.0`):
  - Strictly gated on `enabled && carPlayConnected && buttonIdentifier == 5` (Home button Siri and non-CarPlay usage remain untouched).
  - `SiriLongPressButtonSource` hooks in CarPlay (`-didRecognizeButtonSinglePressUp`, `-didRecognizeLongPress`) post debounced Darwin notification `com.hoan.carplayvnvoice.trigger` and suppress Siri; `-speechInteractionActivityWithTimestamp:` and `-prepareForActivationWithTimestamp:` remain passive pass-through.
  - `SiriActivationService` ABI-checked hooks in SpringBoard (`-activationRequestFromButtonIdentifier:context:`, `-handleActivationRequest:`) suppress button `5` when CarPlay is connected and passive-log button down/up events.
  - Hot-reloadable preferences at `/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.plist` (stat mtime/size cached).
  - Privacy-safe SpringBoard URL dispatch bridge (`com.hoan.carplayvnvoice.openurl`), strictly allowlisting `comgooglemaps://`, `youtubemusic://`, and `youtube://` and logging scheme + ok/fail only.
- Rootless `mobile` voice daemon & CLI (`daemon/`):
  - Installed at `/var/jb/usr/libexec/carplay-vn-voiced` with symlink `/var/jb/usr/bin/carplay-vn-voice-ctl -> ../libexec/carplay-vn-voiced`.
  - Runs as `UserName = mobile` with `ProcessType = Interactive` via `/var/jb/Library/LaunchDaemons/com.hoan.carplayvnvoice.plist` (avoiding 6 MB background jetsam cap).
  - Embeds `daemon/Info.plist` (`__TEXT,__info_plist`) and signs with `daemon/entitlements.plist` (TCC microphone & speech recognition, sensitive URL launch, MediaRemote, audio recording).
  - `AVAudioEngine` + `SFSpeechRecognizer` (`vi-VN`, server-assisted over 4G on A9) capture pipeline preferring `AVAudioSessionPortCarAudio` then `AVAudioSessionPortBluetoothHFP`, synthesized PCM WAV chimes (listen/confirm/error), optional Vietnamese TTS confirmation only if a `vi` voice is installed, safety timers, and mandatory teardown restoring `AVAudioSessionCategoryPlayback` (`MixWithOthers` + `NotifyOthersOnDeactivation`).
  - InnerTube `WEB_REMIX` search with `songs_only=1 -> 0` fallback for YouTube Music/YouTube, `comgooglemaps://` dispatch, and dynamic `MRMediaRemoteSendCommand` media controls.
  - Privacy-safe runtime state JSON (`/var/jb/tmp/carplay-vn-voice-state.json`) and 256 KB rotating log (`/var/jb/tmp/carplay-vn-voice-daemon.log`).
  - CLI subcommands: `version`, `probe`, `status`, `dry-run`, `exec`, `trigger`, `cancel`.
- Unified rootless packaging (`Makefile`, `control`, `layout/DEBIAN/{postinst,prerm,postrm}`, `layout/Library/LaunchDaemons/com.hoan.carplayvnvoice.plist`) with bounded `launchctl` scripts and zero `sbreload` calls.
- Expanded C99 natural Vietnamese driving/media phrases and unit tests (`core/vn_voice_core.c`, `tests/test_vn_voice_core.c`).
- Upgraded `tests/check.sh` (5 checks: C99 unit tests, shell syntax/executable bits, plist validation, `VERSION` consistency, PII/secret scan) and fast 3-job `.github/workflows/build.yml` on `macos-15-intel` with prebuilt `ldid` and Theos `dm.pl`.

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
