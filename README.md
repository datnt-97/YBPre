# YBPre Music

Ứng dụng nghe nhạc đa nền tảng (**Android, iOS & Web**) viết bằng **Flutter**, khai thác nguồn audio từ YouTube **không quảng cáo**, hỗ trợ phát trong nền, cá nhân hóa on-device, lời bài hát đồng bộ, Equalizer DSP, tải nghe Offline và kết nối Hybrid Audio Proxy chống lỗi HTTP 403.

---

## Tính năng nổi bật

- **Nghe nhạc không quảng cáo & phát trong nền** (`just_audio` + `audio_service` + `audio_session`): điều khiển trên màn hình khóa, thanh thông báo, tai nghe Bluetooth, tự dừng khi rút tai nghe.
- **Thuật toán cá nhân hóa On-Device**: theo dõi tín hiệu nghe/bỏ qua/thả tim/thêm playlist, chấm điểm **Time Decay** (bán rã 30 ngày) kết hợp khung giờ trong ngày → tạo **Quick Picks**, **Daily Mix** và **Smart Autoplay**.
- **Tìm kiếm & Thư viện**: tìm kiếm kèm autocomplete, lưu **Yêu thích**, tạo/quản lý **Playlist**, **Import playlist từ link YouTube**, lịch sử nghe, **Sao lưu JSON**.
- **Trình phát nâng cao**:
  - **Dynamic Theme** đổi màu nền & accent theo ảnh bìa bài hát + chế độ **AMOLED Pure Black**.
  - **Synced Lyrics (LRCLIB)**: cuộn theo thời gian thực, chạm vào câu hát để tua.
  - **Preload / Buffer Bar** & **Disk Cache (`LockCachingAudioSource`, LRU 250MB)**: tua tới/lui tức thì không tải lại trên bài ≤ 15 phút; hỗ trợ **HTTP 206 Range Seeking** cho mix dài 1 tiếng+.
  - **Equalizer DSP (Android)** với 6 preset + thanh kéo dải tần, **Loudness Boost**, **Skip Silence**.
  - **SponsorBlock**: tự động bỏ qua đoạn intro/outro/lời nói không phải nhạc.
  - **Sleep Timer** (fade-out mượt), **Tốc độ phát**, **Hàng đợi kéo-thả**.
- **Tải nhạc Offline**: lưu file âm thanh cục bộ (`.m4a`/`.webm`), theo dõi tiến độ tải, quản lý dung lượng & dọn dẹp trong Cài đặt.
- **Bảo mật & Kết nối nhanh bằng QR**: Server hiển thị trang chủ HTML có mã QR (Cloudflare Public / Tailscale Direct), hỗ trợ khóa bằng `API_PASSWORD`; app tích hợp **Camera quét QR** tự điền cả URL lẫn mật khẩu.

---

## Kiến trúc & Cấu trúc thư mục

```text
YBPre/
├── lib/
│   ├── main.dart                     # Khởi tạo AudioService & Riverpod ProviderScope
│   ├── app/
│   │   ├── main_shell.dart           # Bottom navigation + MiniPlayer cố định
│   │   ├── providers.dart            # Riverpod state (Settings, Library, Audio, Lyrics)
│   │   └── theme/app_theme.dart      # Material 3 Dark & AMOLED theme
│   ├── core/
│   │   ├── audio/                    # YbAudioHandler, LockCachingAudioSource, Stream proxy
│   │   ├── database/app_database.dart# SQLite (Android/iOS) + in-memory fallback (Web)
│   │   ├── models/song.dart          # Song, Playlist, UserSignal, LyricsLine
│   │   ├── services/                 # YouTubeService, DownloadService, LyricsService, SponsorBlock
│   │   └── widgets/song_tile.dart    # Song row & action bottom sheet
│   └── features/
│       ├── home/                     # Bảng tin cá nhân hóa
│       ├── search/                   # Tìm kiếm & gợi ý
│       ├── library/                  # Yêu thích, Playlist, Offline, Lịch sử
│       ├── player/                   # MiniPlayer, FullPlayer, EqualizerSheet
│       ├── personalization/          # Time-decay scoring & Smart Autoplay engine
│       └── settings/                 # Proxy URL/Password, QR Scanner, DSP, Theme, Backup
├── backend/
│   ├── server.py                     # FastAPI + in-process yt-dlp + ffmpeg M4A remux + QR UI
│   ├── requirements.txt
│   ├── Dockerfile                    # Deploy Docker / Render / Hugging Face Spaces
│   ├── render.yaml
│   └── deploy/
│       ├── setup_linux.sh            # Tự động cài đặt trên server Linux (systemd)
│       ├── tunnel_notify.py          # Cloudflare Quick Tunnel + Telegram/ntfy/Webhook/SMTP
│       └── setup_anisette.sh         # Self-hosted Anisette v3 server (cổng 6969)
├── .github/workflows/build_ios.yml   # GitHub Actions build file YBPre-iOS-unsigned.ipa
└── codemagic.yaml                    # Cấu hình build iOS dự phòng trên Codemagic (Mac mini M2)
```

---

## Cài đặt & Chạy App (Dev)

```bash
# Cài dependencies
flutter pub get

# Kiểm tra lint & unit test
flutter analyze
flutter test

# Chạy trên Android / iOS
flutter run

# Build APK Debug / Release
flutter build apk --debug
flutter build apk --release
```

> **Lưu ý:** Trên `Windows` cần thêm cấu hình trong `android/gradle.properties` (`kotlin.incremental=false` và giới hạn heap phù hợp) — dự án đã cấu hình sẵn.

---

## Triển khai Audio Proxy Server trên Linux (`PC0L02`)

Server Proxy dùng **`yt-dlp` (in-process, 4 luồng)** + **`ffmpeg -f ipod -movflags +faststart`** để:
- Vượt hoàn toàn giới hạn **PO Token 1MB / HTTP 403** của YouTube trên các MV bản quyền.
- Chuẩn hóa file `ftypdash` sang `ftypM4A` để phát có tiếng chuẩn trên **iOS (`AVPlayer`)** và không bị nhân đôi thời lượng / mất tiếng ở phút thứ 3 trên **Android (`ExoPlayer`)**.
- Cắt khúc **HTTP 206 Range (2MB)** giúp Cloudflare Tunnel không ngắt luồng trên mix dài 1 tiếng+.

### 1. Cài đặt tự động lần đầu (qua SSH)

```bash
curl -fsSL https://raw.githubusercontent.com/datnt971502/YBPre/main/backend/deploy/setup_linux.sh -o setup_linux.sh && sudo bash setup_linux.sh
```

Script sẽ cài `git`, `python3-venv`, `nodejs 22`, `ffmpeg`, `cloudflared` và tạo 2 service `systemd` tự chạy khi reboot:
- `ybpre-proxy.service` (cổng `8787`, bind `0.0.0.0`)
- `ybpre-tunnel.service` (Cloudflare Quick Tunnel + thông báo URL mới qua Telegram/HTTPS)

### 2. Bật mật khẩu bảo mật (`API_PASSWORD`)

```bash
sudo sed -i '/^API_PASSWORD=/d' /etc/ybpre-tunnel.env
echo 'API_PASSWORD="MatKhauCuaBan"' | sudo tee -a /etc/ybpre-tunnel.env
sudo systemctl daemon-reload && sudo systemctl restart ybpre-proxy ybpre-tunnel
```

- Mở qua **Tailscale** (`http://<IP-TAILSCALE>:8787`): tự mở khóa, hiện mã QR chứa sẵn `{"url": "...", "key": "..."}`.
- Mở qua **Cloudflare Public** (`https://xxxx.trycloudflare.com`): khóa màn hình mật khẩu 🔒; toàn bộ API yêu cầu `X-API-Key` hoặc `?key=...`.

### 3. Cập nhật server lên bản mới nhất

```bash
sudo apt-get update -y && sudo apt-get install -y ffmpeg
cd /opt/ybpre && sudo git fetch --all && sudo git reset --hard origin/main
sudo rm -rf /opt/ybpre/backend/cache/*
sudo systemctl restart ybpre-proxy ybpre-tunnel
```

### 4. Kiểm tra trạng thái

```bash
curl -s http://127.0.0.1:8787/health
cat /tmp/ybpre_tunnel_url.txt
sudo systemctl status ybpre-proxy ybpre-tunnel
sudo journalctl -u ybpre-tunnel -n 25 --no-pager
```

---

## Build & Cài đặt iOS (`.ipa`) từ Windows

1. **Tải file `YBPre-iOS-unsigned.ipa`:**
   - **GitHub Actions:** https://github.com/datnt971502/YBPre/actions → chọn run xanh ✅ mới nhất → mục **Artifacts** → tải **`YBPre-iOS-unsigned-ipa`**.
   - **Codemagic (nhanh hơn khi GitHub macOS hết runner):** Đăng nhập https://codemagic.io bằng GitHub → chọn repo → chạy workflow **`YBPre Music iOS (Unsigned IPA)`** (dùng sẵn [codemagic.yaml](codemagic.yaml)).
2. **Cài & ký trực tiếp:**
   - **Không cần SideStore:** dùng **iloader** (`Import IPA`) hoặc **Sideloadly** (bật Wi-Fi Sync để tự gia hạn khi chung mạng PC).
   - **Tự gia hạn trên iPhone:** dùng **iloader** cài `SideStore (Stable)` + bật **LocalDevVPN** (hoặc **WireGuard**) + tạo Shortcuts Automation `Refresh All Apps` mỗi 3–4 ngày.
   - **Tự chạy Anisette Server riêng trên Linux (không qua bên thứ 3):**
     ```bash
     cd /opt/ybpre && sudo bash backend/deploy/setup_anisette.sh
     ```
     Sau đó trỏ **Use custom Anisette server** trong `iloader` / `SideStore` về `http://<IP-TAILSCALE>:6969`.
3. **Bật quyền trên iPhone (lần đầu):**
   - **Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển** → Bật.
   - **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → **Tin cậy (Trust)** Apple ID.

---

## Khắc phục sự cố nhanh

| Triệu chứng | Nguyên nhân & Cách xử lý |
| :--- | :--- |
| App báo `SocketTimeoutException` tới IP `100.x.x.x:8787` | Điện thoại chưa bật **Tailscale** — bật Tailscale hoặc quét QR tab **Cloudflare Public**. |
| Hiện Play nhưng **không có tiếng** (iOS) / thời lượng **gấp đôi** | Server thiếu `ffmpeg` hoặc còn cache file `ftypdash` cũ → cài `ffmpeg`, xóa `backend/cache/*` và restart `ybpre-proxy`. |
| Bài dài 1 tiếng **mất tiếng ở phút thứ 3** | Cập nhật `backend/server.py` mới nhất (đã cắt `HTTP 206` 2MB + tải atomic + remux `ffmpeg`). |
| GitHub Actions báo `job was not acquired by Runner` | Quá tải máy Mac miễn phí của GitHub (không phải lỗi code) → bấm **Re-run all jobs** hoặc build bằng **Codemagic**. |
