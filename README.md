# CarPlay VN Voice

Điều khiển giọng nói tiếng Việt **nhẹ, không cần server ngoài / LLM** qua nút vô-lăng CarPlay (Mazda CX-5) cho **Google Maps** và **YouTube Music / YouTube** trên **iOS 15.8 (Dopamine rootless)**.

Sử dụng `SFSpeechRecognizer` (`vi-VN`, hỗ trợ nhận diện qua mạng 4G trên chip A9) kết hợp parser C99 thuần, âm báo PCM tổng hợp, và tìm kiếm công khai của YouTube Music (InnerTube).

> **English Summary:** Lightweight standalone iOS 15.8 Dopamine rootless Vietnamese voice control triggered from the CarPlay steering-wheel button (`buttonIdentifier` `5` / `6`) for Google Maps navigation, YouTube Music / YouTube playback, and media controls. Packaged as one unified rootless `.deb` (`com.hoan.carplayvnvoice`) containing the CarPlay/SpringBoard intercept tweak and an isolated `mobile` LaunchDaemon/CLI.

## Cách ly an toàn (Strict Isolation)

Dự án này **độc lập hoàn toàn** với:
- **GMapHUD** (không chia sẻ mã nguồn, không hook vào Google Maps, VietMap Live hay `CarPlayTemplateUIHost`).
- **Mazda CMU** (không chỉnh sửa bất kỳ thành phần nào trên CMU).

Tweak (`CarPlayVNVoiceProbe.dylib`) chỉ lọc đúng hai process: `com.apple.springboard` và `com.apple.CarPlayApp`, và mặc định chỉ chặn khi `enabled == YES` và đang trong CarPlay với nút thoại vô-lăng `buttonIdentifier == 6` (nút Home/CarPlay `5`, nút Home/Side/Headset Siri `1`–`4`, và sử dụng ngoài CarPlay được bỏ qua hoàn toàn; có thể bật lại `intercept_carplay_btn5` nếu cần).

## Kiến trúc v0.5.1 (Unified Rootless Package)

- **Tweak (`tweak/`):** `/var/jb/Library/MobileSubstrate/DynamicLibraries/CarPlayVNVoiceProbe.dylib` (+ `.plist` filter)
  - Chặn nút thoại vô-lăng CX-5 (`buttonIdentifier == 6` mặc định; `5` mặc định tắt để không kích hoạt nhầm khi CarPlay khởi động hoặc bấm nút Home) ở `SiriLongPressButtonSource` (CarPlay) và toàn bộ 10 selector `SiriActivationService` (SpringBoard), phát Darwin notification `com.hoan.carplayvnvoice.trigger` có khử trùng lặp liên tiến trình qua `com.hoan.carplayvnvoice.trigger.ts` và cửa sổ chờ khởi động CarPlay `carplay_startup_grace_sec` (`com.hoan.carplayvnvoice.carplay_init_ts`, `CLOCK_UPTIME_RAW`).
  - Bong bóng nổi **Aero Mic Glass (cửa sổ 44×44 pt / đĩa kính 34×34 pt — 2/3 kích cỡ v0.5.0)** trong `CarPlay.app` (`CPVNBubbleWindow` + `CPVNBubbleController`): kính khói `UIBlurEffectStyleSystemUltraThinMaterialDark`, viền bạc mờ bán trong suốt `1,05 pt`, vector micro trắng `#F5F7FA` (`CAShapeLayer`, không PNG), tự mờ `50%` sau `4s` nghỉ, vòng hào quang Soul Red `#D91E36` + sóng âm Cyan `#00D4FF` / Soul Red khi nghe, vòng xoay hổ phách/bạc `#FFB020` khi xử lý; chạm (`0,88×`) để gọi/hủy giọng nói, kéo thả tự hít cạnh (lưu `{edge, y_ratio}`, tránh dock), giữ lâu `0,65s` nhảy về màn hình chia đôi. Cửa sổ gọn `44×44 pt` không bao giờ chặn chạm ngoài bóng và không chiếm focus núm xoay Mazda CX-5.
  - Cầu nối mở URL gốc trên màn hình CarPlay (`com.hoan.carplayvnvoice.carplay_openurl` / `.ack`), focus CarBridge (`com.hoan.carplayvnvoice.carplay_focus` / `.ack`), mở ứng dụng (`com.hoan.carplayvnvoice.carplay_openapp` / `.ack`, gồm `__carbridge_ytm__`, `__carbridge_yt__`, `__auto_tpms__`), về màn hình chính (`com.hoan.carplayvnvoice.carplay_gohome` / `.ack`), và tự về màn hình chia đôi an toàn (`com.hoan.carplayvnvoice.carplay_godashboard` / `.ack`) qua `CARDashboard` + `[CARApplication sharedApplicationLibrary]` (`applicationInfoForBundleIdentifier:` + `allInstalledApplications`, dự phòng `identifierToAppInfoMap`), ưu tiên `com.leftyfl1p.carbridge13.link.<stockId>`, `CBBridged`, và Portal `com.leftyfl1p.carbridge13`; hỗ trợ `comgooglemaps://`, `maps://`, `vnd.youtube.music://`, `youtubemusic://`, `vnd.youtube://`, `youtube://` (tự dự phòng sang cầu nối SpringBoard `com.hoan.carplayvnvoice.openurl`).
- **Daemon & CLI (`daemon/`):** `/var/jb/usr/libexec/carplay-vn-voiced` (symlink `/var/jb/usr/bin/carplay-vn-voice-ctl`)
  - Chạy dưới quyền `mobile` với `ProcessType`/`POSIXSpawnType = Interactive` và tự nâng giới hạn Jetsam lên `48` MB bằng `memorystatus_control` (`MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT`, entitlement `com.apple.private.memorystatus`).
  - Thu âm `AVAudioEngine` (ưu tiên `CarAudio`, dự phòng `BluetoothHFP`; chỉ bật `DefaultToSpeaker` khi không có CarAudio/HFP), phát âm báo WAV PCM in-memory, 17 clip giọng nói `vi-VN-HoaiMyNeural` đóng gói sẵn, gọi `SFSpeechRecognizer` (`vi-VN`), chờ TTS hoàn tất qua `AVSpeechSynthesizerDelegate` trước khi hủy kích hoạt `AVAudioSession`, điều chỉnh âm lượng qua `AVSystemController` sau khi nhả audio session, trả lời ngày/giờ ngoại tuyến, và **luôn khôi phục** `AVAudioSessionCategoryPlayback` (`MixWithOthers` + `NotifyOthersOnDeactivation`, retry 1 lần khi mã `560030580`).
  - Lệnh CLI: `version`, `probe` (read-only), `status`, `test-stt` (im lặng, không đụng `AVAudioSession`), `test-openurl <url>`, `hud-test [phase] [title] [subtitle]`, `dump-carplay`, `godashboard`, `dry-run <câu>`, `exec [--dry-run] <câu>`, `trigger`, `cancel`.
- **Core C99 (`core/`):** Tier 1 NLU tiếng Việt có dấu / không dấu (lọc từ đệm lịch sự, dẫn đường linh hoạt & POI gần đây, chuẩn hóa số đọc tiếng Việt mở rộng, YouTube Music / YouTube với bảo toàn tên bài hát & thể loại, mở ứng dụng, về màn hình chính, âm lượng, hỏi ngày/giờ, điều khiển media; **tuyệt đối không có lệnh gọi điện**).

## Cấu hình (Hot-Reload)

Tùy chọn lưu tại `/var/jb/var/mobile/Library/Preferences/com.hoan.carplayvnvoice.plist` (tự động nạp lại theo `mtime`/`size`):

- `enabled` (bool, mặc định `true`)
- `intercept_short_press` (bool, mặc định `false`)
- `intercept_long_press` (bool, mặc định `true`)
- `intercept_carplay_btn5` (bool, mặc định `false`)
- `intercept_carplay_btn6` (bool, mặc định `true`)
- `debounce_sec` (double, mặc định `1.5`)
- `carplay_startup_grace_sec` (double, mặc định `5.0`, phạm vi `0.0`–`60.0`)
- `no_speech_timeout_sec` (double, mặc định `4.5`)
- `silence_timeout_sec` (double, mặc định `1.4`)
- `hard_max_timeout_sec` (double, mặc định `8.0`)
- `tts_confirmation` (bool, mặc định `true`)
- `hud_enabled` (bool, mặc định `true`)
- `floating_bubble_enabled` (bool, mặc định `true`)
- `keep_split_dashboard` (bool, mặc định `true`)
- `nav_return_to_split_dashboard` (bool, mặc định `false`): chỉ tự về màn hình chia đôi sau `NAVIGATE` khi cả hai đều `true`
- `split_dashboard_nav_delay_sec` (double, mặc định `2.2`, phạm vi `0.8`–`6.0`)
- `voice_prompt_mode` (string, mặc định `bundled_first`: `bundled_first` | `system_first` | `bundled_only` | `system_only` | `off`)
- `ytm_route_mode` (string, mặc định `ytm_inprocess`: `ytm_inprocess` | `carbridge` | `carbridge_dual` | `phone_only` | `carplay_native`)
- `ytm_carbridge_bundle_id` (string, mặc định rỗng)
- `carbridge_portal_bundle_id` (string, mặc định rỗng)
- `ytm_open_carbridge_portal` (bool, mặc định `true`)
- `volume_step` (double, mặc định `0.15`, phạm vi `0.05`–`0.50`)
- `stt_replacements` (dict, mặc định `{}`): thay thế từ/cụm từ nhận sai trước khi parse
- `place_aliases` (dict, mặc định `{}`): ánh xạ địa điểm cá nhân cho `NAVIGATE` (không lưu dữ liệu cá nhân trong repo)
- `app_aliases` (dict, mặc định `{}`): ghi đè `bundle_id` cho `OPEN_APP`

## Build & Kiểm thử cục bộ

```sh
sh tests/check.sh
```

Build gói `.deb` rootless hợp nhất bằng Theos:

```sh
FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_COMPRESSION_TYPE=gzip make package
```

## Cài đặt, Kiểm tra & Gỡ bỏ (iOS 15.8 Dopamine)

```sh
# Kiểm tra SHA-256 trước khi cài
sha256sum -c SHA256SUMS

# Cài đặt / nâng cấp trực tiếp từ bản cũ
dpkg -i com.hoan.carplayvnvoice_0.5.1_iphoneos-arm64.deb
sbreload

# Kiểm tra môi trường chỉ đọc
carplay-vn-voice-ctl probe

# Kiểm tra phân tích lệnh không mở app
carplay-vn-voice-ctl dry-run "dẫn tôi tới sân bay tân sơn nhất"

# Gỡ bỏ hoàn toàn
dpkg --purge com.hoan.carplayvnvoice
sbreload
```

## Riêng tư

Không ghi lại âm thanh, nội dung lời nói, địa chỉ đích, tên bài hát hay raw URL query vào log hoặc file trạng thái. Daemon chỉ ghi `intent`, `bytes`, `status`, `latency_ms` vào `/var/jb/tmp/carplay-vn-voice-daemon.log` (giới hạn 256 KB, xoay vòng `.1`) và `/var/jb/tmp/carplay-vn-voice-state.json`.

## Giấy phép

MIT License — Copyright (c) 2026 HoanNguyen0212.
