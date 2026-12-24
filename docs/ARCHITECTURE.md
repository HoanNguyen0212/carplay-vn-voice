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

The root `Makefile` aggregates `SUBPROJECTS = tweak daemon`, creates `/usr/bin/carplay-vn-voice-ctl -> ../libexec/carplay-vn-voiced` in `after-stage` (without double `/var/jb` prefix), and enforces permissions in `before-package`. `layout/DEBIAN/postinst` and `prerm` use bounded `launchctl` invocations targeting `system/com.hoan.carplayvnvoice` and never call `sbreload`.
