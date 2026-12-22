# Companion Helper App Scaffold (Phase 2 — v0.2.0)

This directory holds the `Info.plist` template for the Phase 2 helper application to be installed at `/var/jb/Applications/CarPlayVNVoiceHelper.app` on iOS 15.8 Dopamine rootless.

## Role in Phase 2

Because `SpringBoard` lacks `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription`, TCC prevents `SpringBoard` from directly capturing microphone audio or invoking `SFSpeechRecognizer` recognition tasks.

The Phase 2 helper app will:

1. Receive activation triggers from the CarPlay steering-wheel tweak (via IPC / `cpvnvoice://` URL scheme).
2. Configure `AVAudioSession` with `.playAndRecord` (CarAudio routing) for short command capture.
3. Run on-device `SFSpeechRecognizer` (`vi-VN`) and pass the transcript to `core/vn_voice_core.c` (`cpvn_parse_command`).
4. Immediately restore `AVAudioSession` to `.playback` on completion, timeout, or error so CarPlay stereo audio is never left stuck in HFP/mono mode.
5. Confirm commands with `AVSpeechSynthesizer` (`Linh`, `vi-VN`) and dispatch `comgooglemaps://`, `youtubemusic://`, `youtube://`, or media-remote commands.

No executable binary is built from `app/` in `v0.1.0`.
