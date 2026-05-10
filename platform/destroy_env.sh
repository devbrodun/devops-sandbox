#!/usr/bin/env bash
set -euo pipefail

ENV_ID="${1:-}"
if [[ -z "$ENV_ID" ]]; then
  echo "Usage: $0 <env_id>"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENVS_DIR="$ROOT/envs"
LOGS_DIR="$ROOT/logs"
NGINX_CONF_DIR="$ROOT/nginx/conf.d"
STATE_FILE="$ENVS_DIR/$ENV_ID.json"

echo "▶ Destroying environment: $ENV_ID"

# ── Kill log shipper ─────────────────────────────────────────────────────────
PID_FILE="$LOGS_DIR/$ENV_ID/log_shipper.pid"
if [[ -f "$PID_FILE" ]]; then
  LOG_PID=$(cat "$PID_FILE")
  kill "$LOG_PID" 2>/dev/null || true
  rm -f "$PID_FILE"
  echo "  ✓ Log shipper stopped (PID $LOG_PID)"
fi

# ── Stop & remove containers with this env label ─────────────────────────────
CONTAINERS=$(docker ps -aq --filter "label=sandbox.env=$ENV_ID")
if [[ -n "$CONTAINERS" ]]; then
  docker stop $CONTAINERS 2>/dev/null || true
  docker rm   $CONTAINERS 2>/dev/null || true
  echo "  ✓ Containers removed"
fi

# ── Remove Docker network ────────────────────────────────────────────────────
NETWORK_NAME="sandbox-net-$ENV_ID"
docker network disconnect "$NETWORK_NAME" sandbox-nginx 2>/dev/null || true
docker network rm "$NETWORK_NAME" 2>/dev/null || true
echo "  ✓ Network removed"

# ── Archive logs ─────────────────────────────────────────────────────────────
if [[ -d "$LOGS_DIR/$ENV_ID" ]]; then
  mkdir -p "$LOGS_DIR/archived"
  mv "$LOGS_DIR/$ENV_ID" "$LOGS_DIR/archived/$ENV_ID"
  echo "  ✓ Logs archived to logs/archived/$ENV_ID/"
fi

# ── Remove Nginx config & reload ─────────────────────────────────────────────
NGINX_CONF="$NGINX_CONF_DIR/$ENV_ID.conf"
if [[ -f "$NGINX_CONF" ]]; then
  rm -f "$NGINX_CONF"
  docker exec sandbox-nginx nginx -s reload 2>/dev/null || true
  echo "  ✓ Nginx config removed and reloaded"
fi

# ── Delete state file ────────────────────────────────────────────────────────
rm -f "$STATE_FILE"
echo ""
echo "✅ Environment $ENV_ID destroyed successfully."
