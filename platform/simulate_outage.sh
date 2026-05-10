#!/usr/bin/env bash
set -euo pipefail

ENV_ID=""
MODE=""

# ── Parse flags ──────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)  ENV_ID="$2"; shift 2 ;;
    --mode) MODE="$2";   shift 2 ;;
    *) echo "Unknown arg: $1"; exit 1 ;;
  esac
done

if [[ -z "$ENV_ID" || -z "$MODE" ]]; then
  echo "Usage: $0 --env <env_id> --mode <crash|pause|network|recover|stress>"
  exit 1
fi

# ── Guard: never target system containers ────────────────────────────────────
PROTECTED=("sandbox-nginx" "sandbox-api" "sandbox-cleanup")
for p in "${PROTECTED[@]}"; do
  if [[ "$ENV_ID" == "$p" ]]; then
    echo "❌ ERROR: Cannot simulate outage on protected container: $p"
    exit 1
  fi
done

CONTAINER=$(docker ps -q --filter "label=sandbox.env=$ENV_ID" | head -1)

if [[ -z "$CONTAINER" && "$MODE" != "recover" ]]; then
  echo "❌ No running container found for env $ENV_ID"
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
STATE_FILE="$ROOT/envs/$ENV_ID.json"

echo "💥 Simulating [$MODE] on environment: $ENV_ID"

case "$MODE" in
  crash)
    docker kill "$CONTAINER"
    echo "✅ Container killed — health monitor should detect within 90s"
    ;;

  pause)
    docker pause "$CONTAINER"
    echo "✅ Container paused — use --mode recover to resume"
    ;;

  network)
    NETWORK_NAME="sandbox-net-$ENV_ID"
    docker network disconnect "$NETWORK_NAME" "$CONTAINER"
    echo "✅ Container disconnected from network — use --mode recover to reconnect"
    # Store what we disconnected for recover
    echo "$NETWORK_NAME" > "$ROOT/envs/${ENV_ID}_disconnected_net"
    ;;

  stress)
    if docker exec "$CONTAINER" which stress-ng &>/dev/null; then
      docker exec -d "$CONTAINER" stress-ng --cpu 2 --timeout 60s
      echo "✅ CPU stress started for 60s inside container"
    else
      echo "⚠️  stress-ng not available in container. Installing..."
      docker exec "$CONTAINER" apt-get install -y stress-ng -q 2>/dev/null || \
        echo "❌ Could not install stress-ng"
    fi
    ;;

  recover)
    # Unpause if paused
    docker unpause "$ENV_ID" 2>/dev/null && echo "✅ Unpaused container" || true

    # Restart if stopped/killed
    if ! docker ps -q --filter "name=$ENV_ID" | grep -q .; then
      docker start "$ENV_ID" 2>/dev/null && echo "✅ Restarted container" || true
    fi

    # Reconnect network if disconnected
    DISC_FILE="$ROOT/envs/${ENV_ID}_disconnected_net"
    if [[ -f "$DISC_FILE" ]]; then
      NETWORK_NAME=$(cat "$DISC_FILE")
      docker network connect "$NETWORK_NAME" "$ENV_ID" 2>/dev/null && \
        echo "✅ Reconnected to network $NETWORK_NAME" || true
      rm -f "$DISC_FILE"
    fi

    # Reset status in state file
    if [[ -f "$STATE_FILE" ]]; then
      TMP=$(mktemp)
      jq '.status = "running"' "$STATE_FILE" > "$TMP" && mv "$TMP" "$STATE_FILE"
    fi

    echo "✅ Recovery complete for $ENV_ID"
    ;;

  *)
    echo "❌ Unknown mode: $MODE"
    echo "   Valid modes: crash | pause | network | recover | stress"
    exit 1
    ;;
esac
