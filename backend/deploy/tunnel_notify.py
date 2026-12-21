#!/usr/bin/env python3
"""
Runs a Cloudflare Quick Tunnel pointing to local YBPre audio proxy (127.0.0.1:8787),
captures the generated https://*.trycloudflare.com URL, saves it to /tmp/ybpre_tunnel_url.txt,
and notifies the user via HTTPS (Telegram / ntfy.sh / Webhook) and/or SMTP email.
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

import httpx

TUNNEL_REGEX = re.compile(r"https://[a-zA-Z0-9-]+\.trycloudflare\.com")
TARGET_URL = os.environ.get("YBPRE_LOCAL_URL", "http://127.0.0.1:8787")
URL_FILE = Path("/tmp/ybpre_tunnel_url.txt")


def _build_message(tunnel_url: str) -> tuple[str, str]:
    hostname = socket.gethostname()
    now = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    subject = f"[YBPre Music] URL Tunnel mới ({hostname})"
    body = (
        f"Server nghe nhạc YBPre Music trên '{hostname}' vừa khởi động lúc {now}.\n\n"
        f"URL Audio Proxy mới:\n{tunnel_url}\n\n"
        f"Health check:\n{tunnel_url}/health\n\n"
        f"Mở app YBPre Music -> Cài đặt -> Audio Proxy Server -> dán URL trên và bấm Lưu."
    )
    return subject, body


def send_telegram(tunnel_url: str) -> bool:
    token = os.environ.get("TELEGRAM_BOT_TOKEN", "").strip()
    chat_id = os.environ.get("TELEGRAM_CHAT_ID", "").strip()
    if not token or not chat_id:
        return False

    subject, body = _build_message(tunnel_url)
    try:
        res = httpx.post(
            f"https://api.telegram.org/bot{token}/sendMessage",
            json={"chat_id": chat_id, "text": f"{subject}\n\n{body}"},
            timeout=15.0,
        )
        res.raise_for_status()
        print(f"[OK] Sent Telegram notification to chat_id={chat_id}", flush=True)
        return True
    except Exception as exc:
        print(f"[ERROR] Telegram failed: {exc}", flush=True)
        return False


def send_ntfy(tunnel_url: str) -> bool:
    topic = os.environ.get("NTFY_TOPIC", "").strip()
    if not topic:
        return False

    subject, body = _build_message(tunnel_url)
    try:
        res = httpx.post(
            f"https://ntfy.sh/{topic}",
            content=body.encode("utf-8"),
            headers={"Title": subject, "Click": tunnel_url},
            timeout=15.0,
        )
        res.raise_for_status()
        print(f"[OK] Sent ntfy notification to https://ntfy.sh/{topic}", flush=True)
        return True
    except Exception as exc:
        print(f"[ERROR] ntfy failed: {exc}", flush=True)
        return False


def send_webhook(tunnel_url: str) -> bool:
    webhook_url = os.environ.get("WEBHOOK_URL", "").strip()
    if not webhook_url:
        return False

    subject, body = _build_message(tunnel_url)
    try:
        res = httpx.post(
            webhook_url,
            json={
                "subject": subject,
                "url": tunnel_url,
                "content": f"**{subject}**\n{body}",
                "text": f"{subject}\n\n{body}",
            },
            timeout=15.0,
        )
        res.raise_for_status()
        print("[OK] Sent Webhook notification", flush=True)
        return True
    except Exception as exc:
        print(f"[ERROR] Webhook failed: {exc}", flush=True)
        return False


def send_email(tunnel_url: str) -> bool:
    smtp_host = os.environ.get("SMTP_HOST", "smtp.gmail.com")
    smtp_port = int(os.environ.get("SMTP_PORT", "587"))
    smtp_user = os.environ.get("SMTP_USER", "").strip()
    smtp_pass = os.environ.get("SMTP_PASS", "").strip()
    mail_to = os.environ.get("MAIL_TO", smtp_user).strip()

    if not smtp_user or not smtp_pass or not mail_to:
        return False

    subject, body = _build_message(tunnel_url)
    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = smtp_user
    msg["To"] = mail_to
    msg.set_content(body)

    try:
        if smtp_port == 465:
            with smtplib.SMTP_SSL(smtp_host, 465, timeout=15) as server:
                server.login(smtp_user, smtp_pass)
                server.send_message(msg)
        else:
            try:
                with smtplib.SMTP(smtp_host, smtp_port, timeout=15) as server:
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
                with smtplib.SMTP_SSL(smtp_host, 465, timeout=15) as server:
                    server.login(smtp_user, smtp_pass)
                    server.send_message(msg)
        print(f"[OK] Sent tunnel URL email to {mail_to}", flush=True)
        return True
    except Exception as exc:
        print(f"[ERROR] Failed to send email: {exc}", flush=True)
        return False


def notify_all(tunnel_url: str) -> None:
    sent = False
    sent |= send_telegram(tunnel_url)
    sent |= send_ntfy(tunnel_url)
    sent |= send_webhook(tunnel_url)
    if not sent:
        send_email(tunnel_url)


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
                notify_all(url)

    return proc.wait()


if __name__ == "__main__":
    sys.exit(main())
