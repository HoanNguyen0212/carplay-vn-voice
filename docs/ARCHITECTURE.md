# Architecture — CarPlay VN Voice

## Design Goals

1. **Zero external servers / LLMs:** All speech recognition (`SFSpeechRecognizer` `vi-VN`), intent parsing (pure C99), and TTS confirmation (`AVSpeechSynthesizer` `vi-VN`) run on-device on iOS 15.8.
2. **Strict isolation:** No code or hook interaction with GMapHUD V2.1.6, Google Maps, VietMap Live, `CarPlayTemplateUIHost`, or Mazda CMU v3.7.6-H2.3.2.
3. **Safe two-phase rollout:** Measure actual iOS 15.8.8 runtime selectors and audio/TCC behavior passively before intercepting any steering-wheel event.

---

## Phase 1: `v0.1.0` Passive Steering-Wheel Probe & Voice Core

### Why SpringBoard Cannot Directly Run `SFSpeechRecognizer`

On iOS 15, Apple enforces TCC (Transparency, Consent, and Control) checks for both microphone capture (`kTCCServiceMicrophone`) and speech recognition (`kTCCServiceSpeechRecognition`) against the host process's bundle `Info.plist`:

- `NSMicrophoneUsageDescription`
- `NSSpeechRecognitionUsageDescription`

`SpringBoard` is a system daemon that does not carry these usage descriptions and does not present normal user-facing app permission prompts. Invoking `AVAudioEngine` recording or `SFSpeechRecognizer` recognition tasks directly inside `SpringBoard` fails TCC enforcement or risks terminating the system shell (`SIGABRT`). Therefore, `SpringBoard` must only act as a lightweight trigger/relay, while audio capture and speech recognition belong in a dedicated helper app bundle.

### Passive `SiriActivation.framework` Probe (`tweak/`)

- **Filter scope:** `com.apple.springboard` and `com.apple.CarPlayApp` only.
- **Zero private link-time dependencies:** `CarPlayVNVoiceProbe.m` links only against `Foundation`, `UIKit`, and `substrate`. Private frameworks (`SiriActivation.framework`, `CarPlay.framework`) and optional system frameworks (`Speech.framework`, `AVFoundation.framework`) are loaded dynamically at runtime via `dlopen` / `NSClassFromString` / `dlsym` after a 1-second background delay so SpringBoard boot is unaffected.
- **Runtime introspection (SpringBoard, once):** Enumerates instance selectors matching `activation`, `button`, `carplay`, or `siri` along with their ObjC type encodings on:
  - `SiriActivationService`
  - `SASActivationRequest`
  - `SiriLongPressButtonSource`
  - `SASSystemState`
  - `SBAssistantController`
- **Defensive, ABI-checked passive hooks:** Before calling `MSHookMessageEx`, the probe verifies the target class and instance method exist and validates the method's return/argument ObjC type encoding so a signature mismatch on iOS 15.8.8 never corrupts registers or crashes SpringBoard. Every installed hook wraps logging in `@try/@catch` and unconditionally invokes the original implementation:
  - `SiriActivationService`: `handleActivationRequest:completion:`, `_handleActivationRequest:completion:`, `prewarmForRequest:completion:`, `buttonDownFromSource:identifier:timestamp:context:`, `buttonUpFromSource:identifier:timestamp:context:`, `buttonLongPressFromSource:identifier:timestamp:context:`
  - `SiriLongPressButtonSource`: `didRecognizeLongPress`, `didRecognizeButtonSinglePressUp`, `prepareForActivationWithTimestamp:`, `speechInteractionActivityWithTimestamp:`
  - `SBAssistantController`: `handleSiriButtonDownEventFromSource:activationEvent:`, `handleSiriButtonUpEventFromSource:`, `activateIgnoringTouches:`
- **Privacy-preserving logging:** Writes structured lines to `/var/jb/tmp/carplay-vn-voice-probe.log` (fallback `/tmp/carplay-vn-voice-probe.log`), capped at 128 KB (truncate-on-overflow). Logs only:
  - ISO-like UTC timestamp, process name, class/selector hit
  - Numeric `requestSource` (+ optional `SASRequestSourceGetName` via `dlsym`), `buttonIdentifier`, `activationEvent`, `activationType`
  - Boolean `carPlayConnected` (via `SASSystemState` / `CARSessionStatus` with `respondsToSelector:`)
  - One-shot `SFSpeechRecognizer` (`vi-VN`) availability / `supportsOnDeviceRecognition`, `AVSpeechSynthesisVoice` (`vi-VN`) identifiers & qualities, and `canOpenURL:` results for `comgooglemaps://`, `youtubemusic://`, `youtube://`
  - **Never** logs audio, transcripts, coordinates, street names, or raw context objects.

### Pure-C99 Vietnamese Voice Core (`core/`)

Portable C99 module with zero dependencies (`-Wall -Wextra -Werror -pedantic`):

- UTF-8 case folding for ASCII and Vietnamese Latin-1 / Extended-A / Extended-B / Extended Additional (`U+1EA0..U+1EF9`) codepoints (byte-length preserving).
- Trimming of ASCII and common UTF-8 whitespace/punctuation.
- Precedence-ordered matching (e.g., `mo youtube music` checked before `mo youtube`, stop/control phrases checked as exact commands).
- Strict RFC-3986 percent-encoding for UTF-8 strings.
- Google Maps deep-link builder: `comgooglemaps://?daddr=<encoded>&directionsmode=driving`.
- YouTube Music InnerTube `WEB_REMIX` payload builder (`hl=vi`, `gl=VN`, optional songs-only filter `EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D`) with safe JSON escaping.
- Strict 11-character `[A-Za-z0-9_-]` `videoId` extractor and `youtubemusic://watch?v=<id>` / `youtube://watch?v=<id>` URL builders.

---

## Phase 2: `v0.2.0` Active Voice Pipeline (Planned)

```text
CarPlay Steering-Wheel Button (verified selector from v0.1.0 probe)
        |
        v
SpringBoard Tweak (active intercept when CarPlay connected)
        |  (IPC via Darwin notify / Mach / cpvnvoice:// URL)
        v
Helper App (/var/jb/Applications/CarPlayVNVoiceHelper.app)
        |-- 1. AVAudioSession .playAndRecord (CarAudio / allowBluetoothHFP)
        |-- 2. SFSpeechRecognizer (vi-VN) live audio buffer capture
        |-- 3. Immediately restore AVAudioSession .playback on finish/timeout
        |-- 4. cpvn_parse_command() (core/vn_voice_core.c)
        |-- 5. AVSpeechSynthesizer confirmation (Linh, vi-VN)
        '-- 6. Dispatch:
               - Navigate -> comgooglemaps://?daddr=<enc>&directionsmode=driving
                            (triggers Google Maps CPNavigationSession -> GMapHUD HUD)
               - Nav Stop -> URL / UI automation hook in Phase 2
               - Music    -> POST https://music.youtube.com/youtubei/v1/search
                            -> cpvn_extract_first_video_id()
                            -> youtubemusic://watch?v=<id>
               - YouTube  -> InnerTube search -> youtube://watch?v=<id>
               - Media    -> MRMediaRemoteSendCommand (pause/play/next/prev)
```

### Audio Session Safety Invariant

Restoring `AVAudioSession` from `.playAndRecord` back to `.playback` immediately after capture ends (including on silence timeout, cancellation, or error) is mandatory so CarPlay does not stay stuck in low-bandwidth HFP/mono call audio routing.

### Why Google Maps Dispatch Integrates Cleanly With GMapHUD

Opening `comgooglemaps://?daddr=<encoded>&directionsmode=driving` delegates route calculation and active turn-by-turn guidance directly to the official Google Maps app, which drives its standard `CPNavigationSession`. Any existing CarPlay HUD consumer (such as GMapHUD) continues receiving navigation metadata transparently without needing any coupling or modification.
