#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENVS_DIR="$ROOT/envs"
LOG_FILE="$ROOT/logs/cleanup.log"

mkdir -p "$ROOT/logs"

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

log "🚀 Cleanup daemon started (PID $$)"

while true; do
  NOW=$(date +%s)

  for STATE_FILE in "$ENVS_DIR"/*.json; do
    [[ -f "$STATE_FILE" ]] || continue

    ENV_ID=$(jq -r '.id'         "$STATE_FILE" 2>/dev/null || echo "")
    CREATED=$(jq -r '.created_at' "$STATE_FILE" 2>/dev/null || echo "0")
    TTL=$(jq -r '.ttl'           "$STATE_FILE" 2>/dev/null || echo "1800")
    STATUS=$(jq -r '.status'     "$STATE_FILE" 2>/dev/null || echo "running")

    [[ -z "$ENV_ID" ]] && continue

    EXPIRES=$(( CREATED + TTL ))

    if (( NOW > EXPIRES )); then
      log "⏰ TTL expired for $ENV_ID (expired $(( NOW - EXPIRES ))s ago) — destroying..."
      "$SCRIPT_DIR/destroy_env.sh" "$ENV_ID" >> "$LOG_FILE" 2>&1 && \
        log "✅ $ENV_ID destroyed by cleanup daemon" || \
        log "❌ Failed to destroy $ENV_ID"
    fi
  done

  sleep 60
done
