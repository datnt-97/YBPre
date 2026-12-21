#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# YBPre Music Audio Proxy - Linux Server Auto-Setup Script
# Installs: Python venv, yt-dlp, Node.js, cloudflared,
#           systemd auto-restart services + email notification
# ============================================================

REPO_URL="${REPO_URL:-https://github.com/datnt971502/YBPre.git}"
INSTALL_DIR="/opt/ybpre"
ENV_FILE="/etc/ybpre-tunnel.env"

if [[ $EUID -ne 0 ]]; then
  echo "Vui lòng chạy script bằng quyền root (sudo bash setup_linux.sh)"
  exit 1
fi

echo "==> [1/6] Cài đặt gói hệ thống (git, python3, curl, nodejs)..."
apt-get update -y
apt-get install -y git python3 python3-venv python3-pip curl ca-certificates gnupg

if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi

echo "==> [2/6] Cài đặt cloudflared..."
if ! command -v cloudflared >/dev/null 2>&1; then
  ARCH=$(dpkg --print-architecture)
  curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${ARCH}.deb" -o /tmp/cloudflared.deb
  dpkg -i /tmp/cloudflared.deb || apt-get install -f -y
  rm -f /tmp/cloudflared.deb
fi

echo "==> [3/6] Pull mã nguồn từ GitHub vào ${INSTALL_DIR}..."
if [[ -d "${INSTALL_DIR}/.git" ]]; then
  git -C "${INSTALL_DIR}" fetch --all
  git -C "${INSTALL_DIR}" reset --hard origin/main
else
  git clone "${REPO_URL}" "${INSTALL_DIR}"
fi

echo "==> [4/6] Tạo Python venv và cài đặt FastAPI + yt-dlp..."
python3 -m venv "${INSTALL_DIR}/backend/.venv"
"${INSTALL_DIR}/backend/.venv/bin/pip" install --upgrade pip
"${INSTALL_DIR}/backend/.venv/bin/pip" install -r "${INSTALL_DIR}/backend/requirements.txt"
chmod +x "${INSTALL_DIR}/backend/deploy/tunnel_notify.py"

echo "==> [5/6] Cấu hình Email nhận URL Tunnel mới (${ENV_FILE})..."
if [[ ! -f "${ENV_FILE}" ]]; then
  read -r -p "Nhập Gmail gửi thông báo (VD: you@gmail.com): " SMTP_USER
  read -r -s -p "Nhập Gmail App Password (16 ký tự, không phải mật khẩu Gmail thường): " SMTP_PASS
  echo ""
  SMTP_PASS="${SMTP_PASS// /}"
  read -r -p "Nhập Email nhận URL (Enter để dùng luôn ${SMTP_USER}): " MAIL_TO
  MAIL_TO="${MAIL_TO:-$SMTP_USER}"

  cat > "${ENV_FILE}" <<EOF
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_USER="${SMTP_USER}"
SMTP_PASS="${SMTP_PASS}"
MAIL_TO="${MAIL_TO}"
YBPRE_LOCAL_URL=http://127.0.0.1:8787
EOF
  chmod 600 "${ENV_FILE}"
else
  echo "Đã có sẵn ${ENV_FILE}, giữ nguyên cấu hình cũ."
fi

echo "==> [6/6] Tạo & kích hoạt systemd services (tự chạy khi khởi động lại máy)..."

cat > /etc/systemd/system/ybpre-proxy.service <<EOF
[Unit]
Description=YBPre Music FastAPI yt-dlp Audio Proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}/backend
ExecStart=${INSTALL_DIR}/backend/.venv/bin/uvicorn server:app --host 127.0.0.1 --port 8787
Restart=always
RestartSec=5
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/ybpre-tunnel.service <<EOF
[Unit]
Description=YBPre Music Cloudflare Quick Tunnel + Email Notifier
After=network-online.target ybpre-proxy.service
Wants=network-online.target ybpre-proxy.service

[Service]
Type=simple
EnvironmentFile=${ENV_FILE}
ExecStart=${INSTALL_DIR}/backend/.venv/bin/python ${INSTALL_DIR}/backend/deploy/tunnel_notify.py
Restart=always
RestartSec=10
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable ybpre-proxy.service ybpre-tunnel.service
systemctl restart ybpre-proxy.service ybpre-tunnel.service

echo ""
echo "============================================================"
echo "HOÀN TẤT! Đang chờ Cloudflare Tunnel cấp URL (5 giây)..."
sleep 5
if [[ -f /tmp/ybpre_tunnel_url.txt ]]; then
  echo "URL Tunnel hiện tại: $(cat /tmp/ybpre_tunnel_url.txt)"
else
  echo "Xem log tunnel bằng lệnh: journalctl -u ybpre-tunnel -n 30 --no-pager"
fi
echo "============================================================"
