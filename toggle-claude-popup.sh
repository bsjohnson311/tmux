#!/bin/bash
# Toggles the Claude Code agent status popup.
# If the popup is open (PID file exists and process is alive), kills it.
# Otherwise opens it.
PIDFILE=/tmp/claude-popup.pid

if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
    kill "$(cat "$PIDFILE")"
else
    tmux display-popup -EE -w 80 -h 18 "python3 ~/.config/tmux/claude-popup.sh"
fi
