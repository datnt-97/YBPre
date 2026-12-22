import asyncio
import hmac
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

import httpx
import yt_dlp
from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, StreamingResponse

app = FastAPI(title="YBPre Music Audio Proxy", version="1.0.0")

# Allow Flutter Web, Android, iOS, and local LAN access
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["Content-Length", "Content-Range", "Accept-Ranges"],
)

CACHE_DIR = Path(__file__).parent / "cache"
CACHE_DIR.mkdir(parents=True, exist_ok=True)
MAX_CACHE_BYTES = 500 * 1024 * 1024  # 500 MB LRU cache

_download_locks: dict[str, asyncio.Lock] = {}
_http_client = httpx.AsyncClient(
    timeout=12.0,
    headers={
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) "
            "Chrome/131.0.0.0 Safari/537.36"
        ),
        "Accept-Language": "vi-VN,vi;q=0.9,en;q=0.8",
    },
)

INNERTUBE_WEB_CONTEXT = {
    "client": {
        "clientName": "WEB",
        "clientVersion": "2.20250115.01.00",
        "hl": "vi",
        "gl": "VN",
    }
}


def _get_lock(key: str) -> asyncio.Lock:
    if key not in _download_locks:
        _download_locks[key] = asyncio.Lock()
    return _download_locks[key]


def _evict_cache_if_needed() -> None:
    files = [f for f in CACHE_DIR.iterdir() if f.is_file() and not f.name.endswith(".part")]
    total = sum(f.stat().st_size for f in files)
    if total <= MAX_CACHE_BYTES:
        return
    files.sort(key=lambda f: f.stat().st_atime)
    for f in files:
        if total <= MAX_CACHE_BYTES * 0.8:
            break
        size = f.stat().st_size
        try:
            f.unlink()
            total -= size
        except OSError:
            pass


def _find_cached_file(video_id: str, quality: str) -> Path | None:
    prefix = f"{video_id}_{quality}."
    for f in CACHE_DIR.iterdir():
        if (
            f.is_file()
            and f.name.startswith(prefix)
            and not f.name.startswith(".tmp_")
            and not f.name.endswith(".part")
            and ".fixed." not in f.name
        ):
            if f.stat().st_size > 1024:
                os.utime(f, None)
                return f
    return None


def _run_ytdlp_download(video_id: str, quality: str) -> Path:
    fmt = {
        "low": "bestaudio[abr<=70]/worstaudio/bestaudio",
        "medium": "bestaudio[abr<=130][ext=m4a]/bestaudio[abr<=130]/bestaudio",
        "high": "bestaudio[ext=m4a]/bestaudio/best",
    }.get(quality, "bestaudio[ext=m4a]/bestaudio/best")

    tmp_prefix = f".tmp_{video_id}_{quality}."
    for old in CACHE_DIR.iterdir():
        if old.is_file() and old.name.startswith(tmp_prefix):
            old.unlink(missing_ok=True)

    out_tmpl = str(CACHE_DIR / f".tmp_{video_id}_{quality}.%(ext)s")
    ydl_opts: dict[str, Any] = {
        "format": fmt,
        "outtmpl": out_tmpl,
        "noplaylist": True,
        "quiet": True,
        "no_warnings": True,
        "fixup": "force",
        "concurrent_fragment_downloads": 4,
        "http_chunk_size": 2 * 1024 * 1024,
        "js_runtimes": {"node": {}},
    }

    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            ydl.download([f"https://www.youtube.com/watch?v={video_id}"])
    except Exception as exc:
        for old in CACHE_DIR.iterdir():
            if old.is_file() and old.name.startswith(tmp_prefix):
                old.unlink(missing_ok=True)
        raise RuntimeError(str(exc))

    downloaded: Path | None = None
    for f in CACHE_DIR.iterdir():
        if f.is_file() and f.name.startswith(tmp_prefix) and not f.name.endswith(".part"):
            if f.stat().st_size > 1024:
                downloaded = f
                break

    if downloaded is None:
        raise RuntimeError("Không tìm thấy file audio hoàn chỉnh sau khi tải.")

    ext = downloaded.suffix.lower() or ".m4a"
    final_path = CACHE_DIR / f"{video_id}_{quality}{ext}"

    # Rebuild raw YouTube ftypdash into universal Apple/Android M4A (ftypM4A + faststart)
    # Raw 'ftypdash' causes silent playback on iOS AVPlayer and 2x duration / 3-min drop on ExoPlayer!
    ffmpeg_bin = shutil.which("ffmpeg") or "/usr/bin/ffmpeg"
    if ext in (".m4a", ".mp4") and Path(ffmpeg_bin).exists():
        fixed_path = CACHE_DIR / f".tmp_{video_id}_{quality}.fixed.m4a"
        remux = subprocess.run(
            [
                ffmpeg_bin,
                "-y",
                "-v",
                "error",
                "-fflags",
                "+genpts+discardcorrupt",
                "-i",
                str(downloaded),
                "-vn",
                "-c:a",
                "copy",
                "-f",
                "ipod",
                "-movflags",
                "+faststart",
                str(fixed_path),
            ],
            capture_output=True,
            text=True,
            timeout=60,
        )
        if remux.returncode == 0 and fixed_path.exists() and fixed_path.stat().st_size > 1024:
            downloaded.unlink(missing_ok=True)
            os.replace(fixed_path, final_path)
        else:
            print(f"[WARN] ffmpeg remux failed: {remux.stderr}", flush=True)
            fixed_path.unlink(missing_ok=True)
            os.replace(downloaded, final_path)
    else:
        if ext in (".m4a", ".mp4"):
            print("[WARN] ffmpeg not installed! Raw ftypdash M4A may not play on iOS/Android.", flush=True)
        os.replace(downloaded, final_path)

    _evict_cache_if_needed()
    return final_path


async def _ensure_audio_file(video_id: str, quality: str) -> Path:
    cached = _find_cached_file(video_id, quality)
    if cached is not None:
        return cached

    lock = _get_lock(f"{video_id}_{quality}")
    async with lock:
        cached = _find_cached_file(video_id, quality)
        if cached is not None:
            return cached
        return await asyncio.to_thread(_run_ytdlp_download, video_id, quality)


TUNNEL_URL_FILE = Path("/tmp/ybpre_tunnel_url.txt")
TAILSCALE_DEFAULT_URL = os.environ.get("TAILSCALE_URL", "http://100.72.159.51:8787")
API_PASSWORD = os.environ.get("API_PASSWORD", "").strip()


def _verify_api_key(request: Request, key: str | None = Query(default=None)) -> None:
    if not API_PASSWORD:
        return
    provided = (request.headers.get("x-api-key") or key or "").strip()
    if not provided or not hmac.compare_digest(provided, API_PASSWORD):
        raise HTTPException(status_code=401, detail="Sai mật khẩu truy cập (API_PASSWORD)")


def _is_private_client(request: Request) -> bool:
    # Requests coming through Cloudflare Tunnel always carry CF-Connecting-IP
    if request.headers.get("cf-connecting-ip"):
        return False
    host = (request.client.host if request.client else "") or ""
    return (
        host.startswith("127.")
        or host.startswith("100.")
        or host.startswith("10.")
        or host.startswith("192.168.")
        or host == "::1"
    )


def _read_tunnel_url() -> str:
    try:
        if TUNNEL_URL_FILE.exists():
            val = TUNNEL_URL_FILE.read_text(encoding="utf-8").strip()
            if val.startswith("http"):
                return val
    except OSError:
        pass
    return ""


@app.get("/", response_class=HTMLResponse)
async def landing_page(
    request: Request,
    p: str | None = Query(default=None),
) -> HTMLResponse:
    # Protect public Cloudflare landing page with a password prompt when API_PASSWORD is set
    unlocked = (
        not API_PASSWORD
        or _is_private_client(request)
        or (p is not None and hmac.compare_digest(p.strip(), API_PASSWORD))
    )

    if not unlocked:
        lock_html = """<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>YBPre Music Server • Xác thực</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: radial-gradient(circle at top, #1b1530 0%, #0d0e14 60%);
      color: #f4f5f7; min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 20px;
    }
    .card {
      width: 100%; max-width: 380px; background: rgba(26, 28, 40, 0.94);
      border: 1px solid rgba(255,255,255,0.08); border-radius: 22px; padding: 28px 24px; text-align: center;
    }
    h1 { font-size: 21px; margin-bottom: 8px; }
    p { font-size: 13px; color: #9ca3af; margin-bottom: 18px; }
    input {
      width: 100%; padding: 12px 14px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.14);
      background: rgba(255,255,255,0.06); color: #fff; font-size: 14px; margin-bottom: 12px;
    }
    button {
      width: 100%; padding: 12px; border: none; border-radius: 12px; font-weight: 700; font-size: 14px;
      background: linear-gradient(135deg, #ff3b5c, #8b5cf6); color: #fff; cursor: pointer;
    }
  </style>
</head>
<body>
  <div class="card">
    <h1>🔒 YBPre Music Server</h1>
    <p>Nhập mật khẩu server để xem mã QR kết nối</p>
    <form method="GET" action="/">
      <input type="password" name="p" placeholder="Mật khẩu (API_PASSWORD)..." required autofocus />
      <button type="submit">Mở khóa</button>
    </form>
  </div>
</body>
</html>"""
        return HTMLResponse(content=lock_html, status_code=200)

    tunnel_url = _read_tunnel_url()
    tailscale_url = TAILSCALE_DEFAULT_URL
    request_origin = str(request.base_url).rstrip("/")
    primary_url = tunnel_url or request_origin or tailscale_url
    qr_tunnel_payload = json.dumps(
        {"url": tunnel_url or primary_url, "key": API_PASSWORD}
        if API_PASSWORD
        else (tunnel_url or primary_url)
    )
    qr_tailscale_payload = json.dumps(
        {"url": tailscale_url, "key": API_PASSWORD}
        if API_PASSWORD
        else tailscale_url
    )
    lock_badge = "🔒 Bảo mật bằng mật khẩu" if API_PASSWORD else "🔓 Chưa đặt mật khẩu"

    html = f"""<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>YBPre Music Server • Quét QR Kết Nối</title>
  <script src="https://cdnjs.cloudflare.com/ajax/libs/qrcodejs/1.0.0/qrcode.min.js"></script>
  <style>
    * {{ box-sizing: border-box; margin: 0; padding: 0; }}
    body {{
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: radial-gradient(circle at top, #1b1530 0%, #0d0e14 60%);
      color: #f4f5f7;
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 20px;
    }}
    .card {{
      width: 100%;
      max-width: 440px;
      background: rgba(26, 28, 40, 0.92);
      border: 1px solid rgba(255, 255, 255, 0.08);
      border-radius: 24px;
      padding: 28px 24px;
      box-shadow: 0 24px 60px rgba(0, 0, 0, 0.5);
      text-align: center;
    }}
    .badge {{
      display: inline-flex;
      align-items: center;
      gap: 8px;
      background: rgba(16, 185, 129, 0.14);
      color: #34d399;
      padding: 6px 14px;
      border-radius: 999px;
      font-size: 12.5px;
      font-weight: 600;
      margin-bottom: 14px;
    }}
    .dot {{ width: 8px; height: 8px; border-radius: 50%; background: #34d399; }}
    h1 {{ font-size: 24px; font-weight: 800; margin-bottom: 6px; }}
    .sub {{ color: #9ca3af; font-size: 13.5px; margin-bottom: 18px; }}
    .tabs {{
      display: flex;
      gap: 8px;
      background: rgba(255, 255, 255, 0.05);
      padding: 4px;
      border-radius: 12px;
      margin-bottom: 18px;
    }}
    .tab {{
      flex: 1;
      border: none;
      background: transparent;
      color: #9ca3af;
      padding: 9px 10px;
      border-radius: 9px;
      font-weight: 600;
      font-size: 13px;
      cursor: pointer;
    }}
    .tab.active {{
      background: #ff3b5c;
      color: #fff;
    }}
    .qr-box {{
      background: #ffffff;
      padding: 16px;
      border-radius: 18px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      margin-bottom: 16px;
      box-shadow: 0 10px 30px rgba(0, 0, 0, 0.3);
    }}
    .url-box {{
      background: rgba(255, 255, 255, 0.06);
      border-radius: 12px;
      padding: 12px 14px;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 13px;
      color: #e5e7eb;
      word-break: break-all;
      margin-bottom: 14px;
    }}
    .btn {{
      width: 100%;
      border: none;
      border-radius: 12px;
      padding: 12px 16px;
      font-size: 14px;
      font-weight: 700;
      cursor: pointer;
      background: linear-gradient(135deg, #ff3b5c, #8b5cf6);
      color: #fff;
    }}
    .hint {{
      margin-top: 14px;
      font-size: 12.5px;
      color: #9ca3af;
      line-height: 1.5;
    }}
  </style>
</head>
<body>
  <div class="card">
    <div class="badge"><span class="dot"></span>YBPre Proxy • {lock_badge}</div>
    <h1>Quét QR Kết Nối Server</h1>
    <p class="sub">Quét mã này trong app YBPre Music để tự động cập nhật cả URL & mật khẩu</p>

    <div class="tabs">
      <button id="tab-tunnel" class="tab active" onclick="selectMode('tunnel')">Cloudflare Public</button>
      <button id="tab-ts" class="tab" onclick="selectMode('tailscale')">Tailscale Direct</button>
    </div>

    <div class="qr-box">
      <div id="qrcode"></div>
    </div>

    <div id="url-display" class="url-box"></div>
    <button class="btn" onclick="copyUrl()">Sao chép URL Server</button>
    <p class="hint">
      • <b>Cloudflare Public</b>: Dùng được mọi mạng 4G/5G/Wi-Fi.<br/>
      • <b>Tailscale Direct</b>: Dùng khi điện thoại bật Tailscale (không đổi URL khi reboot).
    </p>
  </div>

  <script>
    const DISPLAY_URLS = {{
      tunnel: {tunnel_url!r} || {primary_url!r},
      tailscale: {tailscale_url!r}
    }};
    const QR_PAYLOADS = {{
      tunnel: {qr_tunnel_payload},
      tailscale: {qr_tailscale_payload}
    }};
    let currentUrl = DISPLAY_URLS.tunnel;

    function renderQr(mode) {{
      currentUrl = DISPLAY_URLS[mode];
      document.getElementById('url-display').textContent = currentUrl;
      const el = document.getElementById('qrcode');
      el.innerHTML = '';
      const payload = typeof QR_PAYLOADS[mode] === 'string'
        ? QR_PAYLOADS[mode]
        : JSON.stringify(QR_PAYLOADS[mode]);
      new QRCode(el, {{
        text: payload,
        width: 220,
        height: 220,
        colorDark: '#0d0e14',
        colorLight: '#ffffff',
        correctLevel: QRCode.CorrectLevel.M
      }});
    }}

    function selectMode(mode) {{
      document.getElementById('tab-tunnel').classList.toggle('active', mode === 'tunnel');
      document.getElementById('tab-ts').classList.toggle('active', mode === 'tailscale');
      renderQr(mode);
    }}

    function copyUrl() {{
      navigator.clipboard.writeText(currentUrl).then(() => {{
        alert('Đã sao chép: ' + currentUrl);
      }});
    }}

    renderQr('tunnel');
  </script>
</body>
</html>"""
    return HTMLResponse(content=html)


@app.get("/health")
async def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "ts": int(time.time()),
        "auth_required": bool(API_PASSWORD),
        "ffmpeg": bool(shutil.which("ffmpeg") or Path("/usr/bin/ffmpeg").exists()),
        "tailscale_url": TAILSCALE_DEFAULT_URL,
    }


@app.get("/api/stream/{video_id}", dependencies=[Depends(_verify_api_key)])
async def stream_audio(
    video_id: str,
    request: Request,
    quality: str = Query(default="high", pattern="^(low|medium|high)$"),
):
    safe_id = "".join(c for c in video_id if c.isalnum() or c in "-_")
    if len(safe_id) < 5:
        raise HTTPException(status_code=400, detail="Invalid videoId")

    try:
        audio_path = await _ensure_audio_file(safe_id, quality)
    except Exception as exc:
        raise HTTPException(status_code=502, detail=str(exc))

    ext = audio_path.suffix.lower().lstrip(".")
    media_type = {
        "m4a": "audio/mp4",
        "mp4": "audio/mp4",
        "webm": "audio/webm",
        "opus": "audio/ogg",
        "mp3": "audio/mpeg",
    }.get(ext, "audio/mp4")

    file_size = audio_path.stat().st_size
    range_header = request.headers.get("range")

    if not range_header:
        return FileResponse(
            path=audio_path,
            media_type=media_type,
            headers={
                "Accept-Ranges": "bytes",
                "X-Audio-Ext": ext or "m4a",
            },
        )

    # Parse HTTP Range: bytes=start-end for instant seeking in ExoPlayer / AVPlayer / Web.
    # Cap open-ended ranges (bytes=start-) to 2MB chunks so Cloudflare Tunnel never drops
    # long-running streams on 1-hour tracks (ExoPlayer/AVPlayer seamlessly fetch next 2MB).
    MAX_OPEN_RANGE_CHUNK = 2 * 1024 * 1024
    try:
        unit, rng = range_header.split("=", 1)
        if unit.strip().lower() != "bytes":
            raise ValueError("Unsupported range unit")
        start_str, end_str = rng.split("-", 1)
        start = int(start_str) if start_str else 0
        if end_str:
            end = min(int(end_str), file_size - 1)
        else:
            end = min(start + MAX_OPEN_RANGE_CHUNK - 1, file_size - 1)
        if start > end or start >= file_size:
            raise HTTPException(status_code=416, detail="Range Not Satisfiable")
    except HTTPException:
        raise
    except Exception:
        start = 0
        end = min(MAX_OPEN_RANGE_CHUNK - 1, file_size - 1)

    content_length = end - start + 1

    def iter_range():
        with open(audio_path, "rb") as f:
            f.seek(start)
            remaining = content_length
            while remaining > 0:
                chunk = f.read(min(65536, remaining))
                if not chunk:
                    break
                remaining -= len(chunk)
                yield chunk

    return StreamingResponse(
        iter_range(),
        status_code=206,
        media_type=media_type,
        headers={
            "Content-Range": f"bytes {start}-{end}/{file_size}",
            "Accept-Ranges": "bytes",
            "Content-Length": str(content_length),
            "X-Audio-Ext": ext or "m4a",
        },
    )


@app.post("/api/prefetch/{video_id}", dependencies=[Depends(_verify_api_key)])
async def prefetch_audio(
    video_id: str,
    quality: str = Query(default="high", pattern="^(low|medium|high)$"),
) -> dict[str, str]:
    safe_id = "".join(c for c in video_id if c.isalnum() or c in "-_")
    if len(safe_id) >= 5:
        asyncio.create_task(_ensure_audio_file(safe_id, quality))
    return {"status": "queued"}


def _read_text(field: Any) -> str:
    if not field:
        return ""
    if isinstance(field, str):
        return field
    if isinstance(field, dict):
        if isinstance(field.get("simpleText"), str):
            return field["simpleText"]
        runs = field.get("runs")
        if isinstance(runs, list):
            return "".join(str(r.get("text", "")) for r in runs if isinstance(r, dict))
    return ""


def _parse_duration_ms(text: str) -> int:
    parts = text.strip().split(":")
    try:
        nums = [int(p) for p in parts]
    except ValueError:
        return 0
    if len(nums) == 2:
        return (nums[0] * 60 + nums[1]) * 1000
    if len(nums) == 3:
        return (nums[0] * 3600 + nums[1] * 60 + nums[2]) * 1000
    return 0


def _extract_videos(
    node: Any,
    results: list[dict[str, Any]],
    seen: set[str],
    limit: int,
    max_minutes: int | None = None,
) -> None:
    if len(results) >= limit or node is None:
        return
    if isinstance(node, dict):
        for key in ("videoRenderer", "compactVideoRenderer"):
            r = node.get(key)
            if isinstance(r, dict):
                vid = r.get("videoId")
                title = _read_text(r.get("title"))
                length = _read_text(r.get("lengthText"))
                dur_ms = _parse_duration_ms(length) if length else 0
                if (
                    isinstance(vid, str)
                    and vid
                    and title
                    and dur_ms >= 30_000
                    and (max_minutes is None or dur_ms <= max_minutes * 60_000)
                    and vid not in seen
                ):
                    seen.add(vid)
                    artist = (
                        _read_text(r.get("ownerText"))
                        or _read_text(r.get("longBylineText"))
                        or _read_text(r.get("shortBylineText"))
                        or "YouTube"
                    )
                    artist = artist.replace(" - Topic", "").replace("VEVO", "").strip() or "YouTube"
                    results.append(
                        {
                            "id": vid,
                            "title": title,
                            "artist": artist,
                            "thumbnail_url": f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg",
                            "duration_ms": dur_ms,
                        }
                    )
                    if len(results) >= limit:
                        return
        for val in node.values():
            if len(results) >= limit:
                return
            _extract_videos(val, results, seen, limit, max_minutes)
    elif isinstance(node, list):
        for item in node:
            if len(results) >= limit:
                return
            _extract_videos(item, results, seen, limit, max_minutes)


@app.get("/api/search", dependencies=[Depends(_verify_api_key)])
async def search_songs(
    q: str = Query(..., min_length=1),
    limit: int = Query(default=20, ge=1, le=40),
    max_minutes: int | None = Query(default=None),
) -> list[dict[str, Any]]:
    resp = await _http_client.post(
        "https://www.youtube.com/youtubei/v1/search?prettyPrint=false",
        json={"context": INNERTUBE_WEB_CONTEXT, "query": q.strip()},
    )
    results: list[dict[str, Any]] = []
    _extract_videos(resp.json(), results, set(), limit, max_minutes)
    return results


@app.get("/api/related/{video_id}", dependencies=[Depends(_verify_api_key)])
async def related_songs(
    video_id: str,
    limit: int = Query(default=15, ge=1, le=30),
) -> list[dict[str, Any]]:
    resp = await _http_client.post(
        "https://www.youtube.com/youtubei/v1/next?prettyPrint=false",
        json={"context": INNERTUBE_WEB_CONTEXT, "videoId": video_id},
    )
    results: list[dict[str, Any]] = []
    _extract_videos(resp.json(), results, {video_id}, limit, max_minutes=15)
    return results
