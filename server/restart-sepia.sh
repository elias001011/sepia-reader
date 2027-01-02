#!/usr/bin/env bash
# Restart the Sépia sync server, waiting for the old process to actually let
# go of the port before starting the new one. The previous version started
# the replacement after a fixed `sleep 2`, which raced a process that was
# still winding down and died with "address already in use".
#
# Run as: bash ~/sepia-server/restart-sepia.sh
set -u

SERVER_DIR="${SEPIA_SERVER_DIR:-$HOME/sepia-server}"
PATTERN="${SEPIA_PATTERN:-sepia-server/main.py}"
PORT="${SEPIA_PORT:-8888}"
HOST="${SEPIA_HOST:-127.0.0.1}"
case "$HOST" in
  0.0.0.0|""|"::") PROBE_HOST="127.0.0.1" ;;
  *) PROBE_HOST="$HOST" ;;
esac

cd "$SERVER_DIR" || { echo "sepia: no $SERVER_DIR"; exit 1; }

# Match the running server process while never killing an active self-update
# watchdog (which runs from a backup script with --update-watchdog).
server_pids() {
  pgrep -af "$PATTERN" 2>/dev/null | grep -v -- '--update-watchdog' | awk '{print $1}'
}

pids="$(server_pids)"
if [ -n "$pids" ]; then
  kill $pids 2>/dev/null || true
fi

# Wait up to ~10s for every matching process to exit; then force it.
for _ in $(seq 1 50); do
  [ -z "$(server_pids)" ] && break
  sleep 0.2
done
pids="$(server_pids)"
if [ -n "$pids" ]; then
  echo "sepia: old process ignored SIGTERM, sending SIGKILL"
  kill -9 $pids 2>/dev/null || true
  sleep 1
fi

setsid nohup python3 -u "$SERVER_DIR/main.py" \
  >> "$SERVER_DIR/server.log" 2>&1 < /dev/null &

# Give it a moment to bind, then confirm it is actually serving. /healthz is
# built into the server and needs no web/ bundle, so this works headless too.
case "$PROBE_HOST" in
  *:*) URL_HOST="[${PROBE_HOST}]" ;;
  *) URL_HOST="$PROBE_HOST" ;;
esac
HEALTH_URL="http://${URL_HOST}:${PORT}/healthz"
for _ in $(seq 1 25); do
  curl -fs "$HEALTH_URL" >/dev/null 2>&1 && break
  sleep 0.2
done

if curl -fs "$HEALTH_URL" >/dev/null 2>&1; then
  echo "sepia: RUNNING pid=$(server_pids | tr '\n' ' ')"
  curl -s "$HEALTH_URL" || true
  echo
else
  echo "sepia: NOT SERVING on ${PROBE_HOST}:${PORT}"
  tail -12 "$SERVER_DIR/server.log"
  exit 1
fi
