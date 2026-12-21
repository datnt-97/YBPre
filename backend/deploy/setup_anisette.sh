#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Self-hosted Anisette v3 Server on Linux (Port 6969)
# Used by iloader & SideStore so you don't depend on 3rd-party Anisette servers
# ============================================================

if [[ $EUID -ne 0 ]]; then
  echo "Vui lòng chạy script bằng quyền root (sudo bash setup_anisette.sh)"
  exit 1
fi

echo "==> [1/3] Kiểm tra Docker..."
if ! command -v docker >/dev/null 2>&1; then
  echo "Đang cài đặt Docker..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
fi

echo "==> [2/3] Khởi chạy dadoum/anisette-v3-server trên cổng 6969 (auto-restart)..."
docker rm -f ybpre-anisette >/dev/null 2>&1 || true
docker volume create anisette-v3_data >/dev/null

docker run -d \
  --name ybpre-anisette \
  --restart always \
  -p 0.0.0.0:6969:6969 \
  -v anisette-v3_data:/home/Provision/.config/anisette-v3 \
  dadoum/anisette-v3-server

echo "==> [3/3] Kiểm tra kết nối Anisette (chờ 5 giây)..."
sleep 5
if curl -fsS http://127.0.0.1:6969 | grep -q "X-Apple-I-MD"; then
  echo ""
  echo "============================================================"
  echo "✅ ANISETTE SERVER ĐÃ CHẠY THÀNH CÔNG!"
  echo "URL Custom Anisette (Tailscale): http://100.72.159.51:6969"
  echo "URL Custom Anisette (LAN):       http://$(hostname -I | awk '{print $1}'):6969"
  echo "============================================================"
else
  echo "⚠️ Anisette đang khởi tạo dữ liệu lần đầu, kiểm tra log bằng: docker logs ybpre-anisette"
fi
