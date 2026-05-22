# OpenClaude 0.13.0 — OpenGateway URL Bug & Fix

## Bug

OpenClaude 0.13.0 truncates multi-segment URL paths from `OPENAI_BASE_URL`.

```
OPENAI_BASE_URL=https://opengateway.gitlawb.com/v1/xiaomi-mimo
```

OpenClaude internally strips it to `https://opengateway.gitlawb.com/v1` — the `/xiaomi-mimo` path segment is dropped.

**Symptom:** `401 API key required`, 11 retries, then timeout.

**Affected:** All OpenAI-compatible APIs that require a path prefix (not just OpenGateway).

**Status:** 0.13.0 is the latest version — bug is not yet fixed upstream.

## Fix: Local URL-Rewrite Proxy

A Node.js HTTP proxy on `127.0.0.1:18080` that:
1. Rewrites `/v1/*` → `/v1/xiaomi-mimo/*`
2. Injects the API key as `Authorization` header

## Installation

```bash
# On the server where OpenClaude runs:
SUDO_PASS="your_password" bash fix.sh

# Or with custom config:
SUDO_PASS="xxx" bash fix.sh \
  --api-key "ogw_live_..." \
  --model "mimo-v2.5-pro" \
  --target "https://opengateway.gitlawb.com" \
  --base-path "/v1/xiaomi-mimo"
```

The script:
1. Creates `~/proxy-openai.js` (URL rewriter + API key injection)
2. Installs `proxy-openai.service` (systemd, auto-restart on failure)
3. Updates `~/.openclaude/settings.json` to point at `http://127.0.0.1:18080/v1`

## Other Clients (Telegram Bridge, SDK, etc.)

Any process using the OpenClaude SDK needs these environment variables:

```env
OPENAI_API_KEY=dummy
OPENAI_BASE_URL=http://127.0.0.1:18080/v1
OPENAI_MODEL=mimo-v2.5-pro
CLAUDE_CODE_USE_OPENAI=1
```

Add them to `.env` files or systemd `Environment=` directives.

## Architecture

```
┌──────────────────┐     ┌──────────────────┐     ┌──────────────────────────┐
│  OpenClaude      │────▶│  Proxy :18080    │────▶│  opengateway.gitlawb.com │
│  /v1/chat/...    │     │  /v1/chat/...    │     │  /v1/xiaomi-mimo/chat/…  │
│  (no API key)    │     │  + API key       │     │                          │
└──────────────────┘     └──────────────────┘     └──────────────────────────┘
```

## Debugging

```bash
# Proxy logs:
journalctl -u proxy-openai -f

# Test:
curl http://127.0.0.1:18080/v1/chat/completions \
  -X POST -H "Content-Type: application/json" \
  -d '{"model":"mimo-v2.5-pro","messages":[{"role":"user","content":"say OK"}],"max_tokens":10}'

# Service status:
systemctl status proxy-openai
```
