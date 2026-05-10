#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENVS_DIR="$ROOT/envs"
LOGS_DIR="$ROOT/logs"

declare -A FAIL_COUNTS

log_health() {
  local ENV_ID="$1" STATUS="$2" LATENCY="$3"
  local LOG="$LOGS_DIR/$ENV_ID/health.log"
  mkdir -p "$(dirname "$LOG")"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] status=$STATUS latency=${LATENCY}ms" >> "$LOG"
}

echo "🩺 Health poller started (PID $$)"

while true; do
  for STATE_FILE in "$ENVS_DIR"/*.json; do
    [[ -f "$STATE_FILE" ]] || continue

    ENV_ID=$(jq -r '.id'   "$STATE_FILE" 2>/dev/null || echo "")
    PORT=$(jq -r '.port'   "$STATE_FILE" 2>/dev/null || echo "")
    [[ -z "$ENV_ID" || -z "$PORT" ]] && continue

    START_MS=$(date +%s%3N)
    HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
      --max-time 5 "http://localhost:$PORT/health" 2>/dev/null || echo "000")
    END_MS=$(date +%s%3N)
    LATENCY=$(( END_MS - START_MS ))

    log_health "$ENV_ID" "$HTTP_STATUS" "$LATENCY"

    if [[ "$HTTP_STATUS" == "200" ]]; then
      FAIL_COUNTS[$ENV_ID]=0
    else
      FAIL_COUNTS[$ENV_ID]=$(( ${FAIL_COUNTS[$ENV_ID]:-0} + 1 ))
      COUNT=${FAIL_COUNTS[$ENV_ID]}
      echo "⚠️  $ENV_ID health check failed ($COUNT/3) — status: $HTTP_STATUS"

      if (( COUNT >= 3 )); then
        echo "🚨 WARNING: $ENV_ID is DEGRADED (3+ consecutive failures)"
        TMP=$(mktemp)
        jq '.status = "degraded"' "$STATE_FILE" > "$TMP" && mv "$TMP" "$STATE_FILE"
      fi
    fi
  done

  sleep 30
done
