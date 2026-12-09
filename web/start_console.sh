#!/usr/bin/env bash
# Starts the JA-WW Console in the background (keeps running after you log
# out / close Jupyter). Safe to run repeatedly: does nothing if it's running.
#   ./start_console.sh          start
#   ./start_console.sh status   is it running?
cd "$(dirname "$0")"
PIDFILE="instance/console.pid"
LOG="instance/console.log"
mkdir -p instance

# Use the virtual environment if there is one, else the user's python3.
if [ -x ".venv/bin/python" ]; then PY=".venv/bin/python"; else PY="python3"; fi

running() { [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }

if [ "$1" = "status" ]; then
  if running; then echo "Console is running (pid $(cat "$PIDFILE")). Log: $LOG"; exit 0
  else echo "Console is NOT running."; exit 1; fi
fi

if running; then
  echo "Console already running (pid $(cat "$PIDFILE"))."
  exit 0
fi

nohup "$PY" run_console.py >> "$LOG" 2>&1 &
echo $! > "$PIDFILE"
sleep 3
if running; then
  echo "Console started (pid $(cat "$PIDFILE")). Log: $LOG"
  tail -n 8 "$LOG"
else
  echo "Console failed to start. Last lines of $LOG:"
  tail -n 30 "$LOG"
  exit 1
fi
