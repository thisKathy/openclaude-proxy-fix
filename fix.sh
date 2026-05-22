#!/bin/bash
# OpenClaude 0.13.0 — OpenGateway Proxy Fix
# Problem: OpenClaude truncates multi-segment URL paths
#          /v1/xiaomi-mimo becomes /v1 → 401 API key required
# Fix: Local HTTP proxy on port 18080 rewrites the URL and injects the API key
#
# Usage: bash fix.sh [--api-key KEY] [--model MODEL] [--target URL] [--port PORT]

set -euo pipefail

# Defaults
API_KEY="${OPENCLAUDE_API_KEY:?Set OPENCLAUDE_API_KEY or pass --api-key}"
MODEL="${OPENCLAUDE_MODEL:-mimo-v2.5-pro}"
TARGET="${OPENCLAUDE_TARGET:-https://opengateway.gitlawb.com}"
BASE_PATH="${OPENCLAUDE_BASE_PATH:-/v1/xiaomi-mimo}"
PORT="${OPENCLAUDE_PROXY_PORT:-18080}"
PROXY_SCRIPT="$HOME/proxy-openai.js"
SERVICE_NAME="proxy-openai"

# Parse args
while [[ $# -gt 0 ]]; do
  case $1 in
    --api-key) API_KEY="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --base-path) BASE_PATH="$2"; shift 2 ;;
    *) echo "Unknown: $1"; exit 1 ;;
  esac
done

echo "=== OpenClaude Proxy Fix ==="
echo "Target:  $TARGET$BASE_PATH"
echo "Port:    $PORT"
echo "Model:   $MODEL"

# 1. Write proxy script
echo "[1/4] Writing proxy script..."
cat > "$PROXY_SCRIPT" << PROXYEOF
const http = require('http');
const https = require('https');
const url = require('url');

const API_KEY = '$API_KEY';
const TARGET = '$TARGET';
const BASE_PATH = '$BASE_PATH';
const PORT = $PORT;

const server = http.createServer((req, res) => {
  // Rewrite /v1/* → /v1/xiaomi-mimo/*
  const targetPath = req.url.replace('/v1/', BASE_PATH + '/');
  const targetUrl = TARGET + targetPath;

  const parsed = url.parse(targetUrl);
  const opts = {
    hostname: parsed.hostname,
    port: 443,
    path: parsed.pathname + (parsed.search || ''),
    method: req.method,
    headers: { ...req.headers, host: parsed.hostname, 'authorization': 'Bearer ' + API_KEY },
  };
  delete opts.headers['x-api-key'];

  const proxy = https.request(opts, (proxyRes) => {
    res.writeHead(proxyRes.statusCode, proxyRes.headers);
    proxyRes.pipe(res);
  });
  proxy.on('error', (e) => {
    console.error('proxy error:', e.message);
    res.writeHead(502);
    res.end('proxy error');
  });
  req.pipe(proxy);
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('Proxy on 127.0.0.1:' + PORT + ' → ' + TARGET + BASE_PATH);
});
PROXYEOF

# 2. Write systemd service
echo "[2/4] Creating systemd service..."
SUDO_PASS="${SUDO_PASS:-}"
if [ -n "$SUDO_PASS" ]; then
  echo "$SUDO_PASS" | sudo -S tee /etc/systemd/system/${SERVICE_NAME}.service > /dev/null << SVCEOF
[Unit]
Description=OpenAI Proxy for OpenClaude
After=network.target

[Service]
Type=simple
ExecStart=$(which node) $PROXY_SCRIPT
Restart=always
RestartSec=5
User=$(whoami)

[Install]
WantedBy=multi-user.target
SVCEOF
else
  sudo tee /etc/systemd/system/${SERVICE_NAME}.service > /dev/null << SVCEOF
[Unit]
Description=OpenAI Proxy for OpenClaude
After=network.target

[Service]
Type=simple
ExecStart=$(which node) $PROXY_SCRIPT
Restart=always
RestartSec=5
User=$(whoami)

[Install]
WantedBy=multi-user.target
SVCEOF
fi

# 3. Enable and start
echo "[3/4] Starting service..."
if [ -n "$SUDO_PASS" ]; then
  echo "$SUDO_PASS" | sudo -S systemctl daemon-reload
  echo "$SUDO_PASS" | sudo -S systemctl enable ${SERVICE_NAME}
  # Kill old if running
  pkill -f "node.*proxy-openai" 2>/dev/null || true
  sleep 1
  echo "$SUDO_PASS" | sudo -S systemctl restart ${SERVICE_NAME}
else
  sudo systemctl daemon-reload
  sudo systemctl enable ${SERVICE_NAME}
  pkill -f "node.*proxy-openai" 2>/dev/null || true
  sleep 1
  sudo systemctl restart ${SERVICE_NAME}
fi
sleep 2

# 4. Write OpenClaude settings
echo "[4/4] Updating OpenClaude settings..."
mkdir -p "$HOME/.openclaude"
cat > "$HOME/.openclaude/settings.json" << JSONEOF
{
  "env": {
    "OPENAI_API_KEY": "dummy",
    "OPENAI_BASE_URL": "http://127.0.0.1:${PORT}/v1",
    "OPENAI_MODEL": "$MODEL",
    "CLAUDE_CODE_USE_OPENAI": "1"
  },
  "model": "$MODEL"
}
JSONEOF

# Verify
echo ""
echo "=== Status ==="
systemctl is-active ${SERVICE_NAME} && echo "Proxy:   OK (port $PORT)" || echo "Proxy:   FAILED"
curl -sf http://127.0.0.1:${PORT}/v1/chat/completions -X POST \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ping\"}],\"max_tokens\":5}" \
  > /dev/null 2>&1 && echo "API:     OK" || echo "API:     FAILED (check logs: journalctl -u ${SERVICE_NAME} -n 20)"
echo ""
echo "Done. OpenClaude should now work with: openclaude --print 'hello'"
