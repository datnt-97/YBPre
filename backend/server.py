import asyncio
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, StreamingResponse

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
        if f.is_file() and f.name.startswith(prefix) and not f.name.endswith(".part"):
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

    out_tmpl = str(CACHE_DIR / f"{video_id}_{quality}.%(ext)s")
    cmd = [
        sys.executable,
        "-m",
        "yt_dlp",
        "--no-playlist",
        "--no-warnings",
        "--js-runtimes",
        "node",
        "-f",
        fmt,
        "-o",
        out_tmpl,
        f"https://www.youtube.com/watch?v={video_id}",
    ]

    result = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        timeout=60,
    )
    if result.returncode != 0:
        err = (result.stderr or result.stdout or "yt-dlp failed").strip()
        raise RuntimeError(err.splitlines()[-1] if err else "yt-dlp failed")

    cached = _find_cached_file(video_id, quality)
    if cached is None:
        raise RuntimeError("Không tìm thấy file audio sau khi tải.")
    _evict_cache_if_needed()
    return cached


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


@app.get("/health")
async def health() -> dict[str, Any]:
    return {"status": "ok", "ts": int(time.time())}


@app.get("/api/stream/{video_id}")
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

    # Parse HTTP Range: bytes=start-end for instant seeking in ExoPlayer / AVPlayer / Web
    try:
        unit, rng = range_header.split("=", 1)
        if unit.strip().lower() != "bytes":
            raise ValueError("Unsupported range unit")
        start_str, end_str = rng.split("-", 1)
        start = int(start_str) if start_str else 0
        end = int(end_str) if end_str else file_size - 1
        end = min(end, file_size - 1)
        if start > end or start >= file_size:
            raise HTTPException(status_code=416, detail="Range Not Satisfiable")
    except HTTPException:
        raise
    except Exception:
        start, end = 0, file_size - 1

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


@app.post("/api/prefetch/{video_id}")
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


@app.get("/api/search")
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


@app.get("/api/related/{video_id}")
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
