#!/usr/bin/env bash
set -euo pipefail

# ── Args ────────────────────────────────────────────────────────────────────
ENV_NAME="${1:-}"
TTL="${2:-1800}"   # default 30 min in seconds

if [[ -z "$ENV_NAME" ]]; then
  echo "Usage: $0 <name> [ttl_seconds]"
  exit 1
fi

# ── Paths ────────────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENVS_DIR="$ROOT/envs"
LOGS_DIR="$ROOT/logs"
NGINX_CONF_DIR="$ROOT/nginx/conf.d"

mkdir -p "$ENVS_DIR" "$NGINX_CONF_DIR"

# ── Generate unique env ID ───────────────────────────────────────────────────
ENV_ID="env-$(cat /proc/sys/kernel/random/uuid | tr -d '-' | head -c 8)"
CREATED_AT=$(date +%s)
PORT=$(( RANDOM % 100 + 8080 ))   # random port 8080-8179

echo "▶ Creating environment: $ENV_NAME (ID: $ENV_ID, TTL: ${TTL}s, Port: $PORT)"

# ── Docker network ───────────────────────────────────────────────────────────
NETWORK_NAME="sandbox-net-$ENV_ID"
docker network create "$NETWORK_NAME"
docker network connect "$NETWORK_NAME" sandbox-nginx 2>/dev/null || true

# ── Start app container ──────────────────────────────────────────────────────
mkdir -p "$LOGS_DIR/$ENV_ID"

docker run -d \
  --name "$ENV_ID" \
  --network "$NETWORK_NAME" \
  --label "sandbox.env=$ENV_ID" \
  --label "sandbox.name=$ENV_NAME" \
  -p "$PORT:5000" \
  -e "ENV_ID=$ENV_ID" \
  sandbox-demo-app:latest

# ── Write state file (atomic) ────────────────────────────────────────────────
STATE_FILE="$ENVS_DIR/$ENV_ID.json"
TMP_FILE="$STATE_FILE.tmp"

cat > "$TMP_FILE" << JSON
{
  "id": "$ENV_ID",
  "name": "$ENV_NAME",
  "created_at": $CREATED_AT,
  "ttl": $TTL,
  "port": $PORT,
  "status": "running",
  "container": "$ENV_ID"
}
JSON

mv "$TMP_FILE" "$STATE_FILE"

# ── Nginx config ─────────────────────────────────────────────────────────────
cat > "$NGINX_CONF_DIR/$ENV_ID.conf" << NGINX
upstream $ENV_ID {
    server $ENV_ID:5000;
}
server {
    listen 80;
    server_name $ENV_ID.sandbox.local;
    location / {
        proxy_pass http://$ENV_ID;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
NGINX

docker exec sandbox-nginx nginx -s reload

# ── Log shipping (Approach A) ────────────────────────────────────────────────
docker logs -f "$ENV_ID" >> "$LOGS_DIR/$ENV_ID/app.log" 2>&1 &
LOG_PID=$!
echo "$LOG_PID" > "$LOGS_DIR/$ENV_ID/log_shipper.pid"

echo ""
echo "✅ Environment ready!"
echo "   ID:      $ENV_ID"
echo "   Name:    $ENV_NAME"
echo "   URL:     http://$(curl -s ifconfig.me 2>/dev/null || echo 'localhost'):$PORT"
echo "   TTL:     ${TTL}s (expires at $(date -d @$(( CREATED_AT + TTL )) '+%Y-%m-%d %H:%M:%S'))"
echo "   Health:  http://$(curl -s ifconfig.me 2>/dev/null || echo 'localhost'):$PORT/health"
