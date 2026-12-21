FROM python:3.11-slim

# Install Node.js (required by yt-dlp JS challenge solver) & curl
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl ca-certificates gnupg ffmpeg \
    && curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY server.py .

ENV PORT=8787
EXPOSE 8787

CMD ["sh", "-c", "uvicorn server:app --host 0.0.0.0 --port ${PORT:-8787}"]
