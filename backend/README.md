# YBPre Music Audio Proxy Server

Lightweight FastAPI + `yt-dlp` + Node.js audio streaming proxy for **YBPre Music** (Android, iOS & Web).
Provides ad-free audio-only streaming with HTTP 206 Range Seeking, 500MB LRU disk cache, background prefetching, and CORS support.

## Endpoints
- `GET /health` — Health check
- `GET /api/search?q=...&limit=20` — YouTube InnerTube search
- `GET /api/related/{video_id}?limit=15` — Related tracks
- `GET /api/stream/{video_id}?quality=high|medium|low` — Audio-only stream with HTTP 206 Range Seeking
- `POST /api/prefetch/{video_id}?quality=high` — Pre-cache next track in background

## Chạy Local (Windows / macOS / Linux)
```bash
python -m venv .venv
# Windows:
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\uvicorn server:app --host 0.0.0.0 --port 8787
```

## Deploy Public Miễn Phí (Render / Railway / Docker)
1. Push thư mục `backend/` (hoặc cả repo) lên GitHub (Public/Private).
2. Vào [Render.com](https://render.com) → **New +** → **Web Service** → chọn repo GitHub của bạn:
   - **Root Directory**: `backend`
   - **Runtime**: `Docker`
   - Bấm **Create Web Service** → nhận URL public dạng `https://ybpre-music-proxy.onrender.com`.
3. Mở app **YBPre Music** → **Cài đặt** → **Audio Proxy Server** → nhập URL public vừa tạo và bấm **Lưu**.
