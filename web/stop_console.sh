#!/usr/bin/env bash
# Stops the JA-WW Console.
cd "$(dirname "$0")"
PIDFILE="instance/console.pid"
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  kill "$(cat "$PIDFILE")" && rm -f "$PIDFILE" && echo "Console stopped."
else
  echo "Console was not running."
  rm -f "$PIDFILE"
fi
