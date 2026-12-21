#!/usr/bin/env python3
"""
Runs a Cloudflare Quick Tunnel pointing to local YBPre audio proxy (127.0.0.1:8787),
captures the generated https://*.trycloudflare.com URL, saves it to /tmp/ybpre_tunnel_url.txt,
and sends an email notification via SMTP whenever the server/tunnel restarts.
"""
import os
import re
import smtplib
import socket
import subprocess
import sys
from datetime import datetime
from email.message import EmailMessage
from pathlib import Path

TUNNEL_REGEX = re.compile(r"https://[a-zA-Z0-9-]+\.trycloudflare\.com")
TARGET_URL = os.environ.get("YBPRE_LOCAL_URL", "http://127.0.0.1:8787")
URL_FILE = Path("/tmp/ybpre_tunnel_url.txt")


def send_email(tunnel_url: str) -> None:
    smtp_host = os.environ.get("SMTP_HOST", "smtp.gmail.com")
    smtp_port = int(os.environ.get("SMTP_PORT", "587"))
    smtp_user = os.environ.get("SMTP_USER", "").strip()
    smtp_pass = os.environ.get("SMTP_PASS", "").strip()
    mail_to = os.environ.get("MAIL_TO", smtp_user).strip()

    if not smtp_user or not smtp_pass or not mail_to:
        print("[WARN] SMTP_USER / SMTP_PASS / MAIL_TO not configured; skipping email.", flush=True)
        return

    hostname = socket.gethostname()
    now = datetime.now().strftime("%Y-%m-%d %H:%M:%S")

    msg = EmailMessage()
    msg["Subject"] = f"[YBPre Music] URL Tunnel mới ({hostname})"
    msg["From"] = smtp_user
    msg["To"] = mail_to
    msg.set_content(
        f"Server nghe nhạc YBPre Music trên '{hostname}' vừa khởi động lại lúc {now}.\n\n"
        f"URL Audio Proxy mới:\n{tunnel_url}\n\n"
        f"Kiểm tra hoạt động:\n{tunnel_url}/health\n\n"
        f"Hướng dẫn: Mở app YBPre Music -> Cài đặt -> Audio Proxy Server -> dán URL trên và bấm Lưu.\n"
    )

    # Try configured port first, then automatically fallback to SSL port 465
    try:
        if smtp_port == 465:
            with smtplib.SMTP_SSL(smtp_host, 465, timeout=20) as server:
                server.login(smtp_user, smtp_pass)
                server.send_message(msg)
        else:
            try:
                with smtplib.SMTP(smtp_host, smtp_port, timeout=20) as server:
                    server.ehlo()
                    server.starttls()
                    server.ehlo()
                    server.login(smtp_user, smtp_pass)
                    server.send_message(msg)
            except Exception as first_err:
                print(
                    f"[WARN] SMTP port {smtp_port} failed ({first_err}), retrying SSL port 465...",
                    flush=True,
                )
                with smtplib.SMTP_SSL(smtp_host, 465, timeout=20) as server:
                    server.login(smtp_user, smtp_pass)
                    server.send_message(msg)
        print(f"[OK] Sent tunnel URL email to {mail_to}", flush=True)
    except Exception as exc:
        print(f"[ERROR] Failed to send email: {exc}", flush=True)


def main() -> int:
    cmd = [
        "cloudflared",
        "tunnel",
        "--url",
        TARGET_URL,
        "--no-autoupdate",
    ]
    print(f"[INFO] Starting Cloudflare Tunnel -> {TARGET_URL}", flush=True)
    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
    )

    notified = False
    assert proc.stdout is not None
    for line in proc.stdout:
        print(line, end="", flush=True)
        if not notified:
            match = TUNNEL_REGEX.search(line)
            if match:
                url = match.group(0)
                notified = True
                URL_FILE.write_text(url + "\n", encoding="utf-8")
                print(f"[OK] Tunnel URL captured: {url}", flush=True)
                send_email(url)

    return proc.wait()


if __name__ == "__main__":
    sys.exit(main())
