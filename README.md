# CarPlay VN Voice

Điều khiển giọng nói tiếng Việt **nhẹ, chạy 100% trên thiết bị** qua nút vô-lăng CarPlay cho **Google Maps** và **YouTube Music / YouTube** trên **iOS 15.8 (Dopamine rootless)**.

Không cần server ngoài, không cần LLM, sử dụng `SFSpeechRecognizer` (`vi-VN`) có sẵn của iOS kết hợp tìm kiếm công khai của YouTube Music (InnerTube).

> **English Summary:** Lightweight standalone iOS 15.8 Dopamine rootless Vietnamese voice control triggered from the CarPlay steering-wheel button for Google Maps navigation and YouTube Music / YouTube playback. Runs 100% on-device using Apple's `SFSpeechRecognizer` (`vi-VN`) and public YouTube Music search — no external server or LLM required.

## Cách ly an toàn (Strict Isolation)

Dự án này **độc lập hoàn toàn** với:
- **GMapHUD V2.1.6** (không chia sẻ mã nguồn, không hook vào Google Maps / VietMap Live / `CarPlayTemplateUIHost`).
- **Mazda CMU v3.7.6-H2.3.2** (không chỉnh sửa bất kỳ thành phần nào trên CMU).

Tweak Step 1 (`com.hoan.carplayvnvoice`) chỉ lọc đúng hai process: `com.apple.springboard` và `com.apple.CarPlayApp`, và ở phiên bản `v0.1.0` hoàn toàn **chỉ đọc (passive read-only)** — không chặn, không thay đổi hành vi Siri hoặc CarPlay gốc.

## Lộ trình 2 giai đoạn (2-Phase Roadmap)

- **v0.1.0 (Step 1 — Hiện tại):**
  - Pure-C99 Vietnamese voice intent parser + URL/InnerTube JSON core kèm unit test nghiêm ngặt.
  - Probe tweak chỉ đọc cho nút vô-lăng CarPlay (`SiriActivation.framework`, `SBAssistantController`) để thu thập selector/encoding thực tế trên iOS 15.8.8, cùng khả năng `SFSpeechRecognizer` `vi-VN`, giọng đọc `vi-VN`, và các URL scheme.
  - Khung cấu hình (`app/`) cho helper app của Giai đoạn 2.
- **v0.2.0 (Step 2 — Tiếp theo):**
  - Chặn có điều kiện nút vô-lăng khi CarPlay kết nối (tùy chọn giữ hành vi Siri gốc khi cần).
  - Helper app cài tại `/var/jb/Applications/` để giữ quyền TCC microphone & speech recognition, thu âm `AVAudioSession` `.playAndRecord` (CarAudio) và khôi phục ngay `.playback`.
  - Nhận diện giọng nói `SFSpeechRecognizer` (`vi-VN`), phản hồi âm thanh `AVSpeechSynthesizer` (`Linh`, `vi-VN`).
  - Điều hướng qua `comgooglemaps://` (tự động cấp dữ liệu cho `CPNavigationSession` -> GMapHUD HUD) và phát nhạc qua `music.youtube.com/youtubei/v1/search` -> `youtubemusic://watch?v=<id>`.

## Cấu trúc thư mục

- `core/` — Bộ phân tích lệnh tiếng Việt & tạo URL/JSON bằng C99 thuần.
- `tests/` — Unit test nghiêm ngặt và script kiểm tra `tests/check.sh`.
- `tweak/` — Passive probe tweak Theos rootless (`iphoneos-arm64`).
- `app/` — Template `Info.plist` và ghi chú cho helper app Giai đoạn 2.
- `docs/ARCHITECTURE.md` — Thiết kế kỹ thuật chi tiết cho v0.1.0 và v0.2.0.
- `.github/workflows/build.yml` — CI tự động chạy test trên Ubuntu và đóng gói `.deb` rootless trên `macos-15`.

## Build & Kiểm thử cục bộ (Local Test)

Chạy unit test C99 (`-std=c99 -Wall -Wextra -Werror -pedantic`), kiểm tra cú pháp shell, và quét rò rỉ dữ liệu nhạy cảm:

```sh
sh tests/check.sh
```

Build gói `.deb` rootless bằng Theos (trên macOS hoặc môi trường đã cài Theos + iOS SDK):

```sh
FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless THEOS_PACKAGE_COMPRESSION_TYPE=gzip make -C tweak package
```

## Hướng dẫn cài đặt & gỡ bỏ an toàn Step 1 Probe (iOS 15.8 Dopamine)

> Lưu ý: Tweak `v0.1.0` chỉ ghi metadata không nhạy cảm (timestamp, tên selector, mã số `requestSource` / `buttonIdentifier` / `activationEvent`, trạng thái boolean CarPlay & `vi-VN`). Không ghi âm thanh, không ghi lời nói, không ghi tọa độ hay tên đường.

### Cài đặt

```sh
# Tải file .deb đã được CI kiểm chứng từ GitHub Releases v0.1.0, kiểm tra SHA-256:
sha256sum -c SHA256SUMS

# Cài đặt gói rootless trên iPhone (Dopamine)
dpkg -i com.hoan.carplayvnvoice_0.1.0_iphoneos-arm64.deb
sbreload
```

### Thu thập log probe

Sau khi kết nối CarPlay và bấm giữ/bấm thả nút vô-lăng vài lần, kiểm tra file log (giới hạn 128 KB, tự động xóa khi tràn):

```sh
cat /var/jb/tmp/carplay-vn-voice-probe.log
```

### Gỡ bỏ hoàn toàn

```sh
dpkg -r com.hoan.carplayvnvoice
rm -f /var/jb/tmp/carplay-vn-voice-probe.log
sbreload
```

## Giấy phép

MIT License — Copyright (c) 2026 HoanNguyen0212.
