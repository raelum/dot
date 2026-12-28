#!/bin/sh
# Pipe copy-mode selection to the current agy/pi pane, or the last-focused / most recently active one in the session.
set -e

SESSION_ID="$1"
SOURCE_PANE="$2"
CLIENT_TTY="$3"

# Match agent panes by process name (agy runs under ld-linux-* on Termux)
TARGET=$(tmux list-panes -s -t "$SESSION_ID" \
  -F "#{pane_id}	#{pane_current_command}	#{window_last_flag}	#{window_activity}" | awk -F '\t' -v p="$SOURCE_PANE" '
    BEGIN { best = -1 }
    function is_agent(cmd) { return cmd == "pi" || cmd == "agy" || cmd ~ /^ld-linux/ }
    is_agent($2) {
      if ($1 == p) { print $1; found = 1; exit }
      if ($3 == 1 && !last_pick) { last_pick = $1 }
      if ($4 + 0 > best) { best = $4 + 0; act_pick = $1 }
    }
    END {
      if (!found) {
        if (last_pick) print last_pick
        else if (act_pick) print act_pick
      }
    }
  ')

if [ -z "$TARGET" ]; then
  if [ -n "$CLIENT_TTY" ]; then
    tmux display-message -c "$CLIENT_TTY" "No agy or pi pane in session"
  else
    tmux display-message "No agy or pi pane in session"
  fi
  exit 0
fi

# Exit copy mode on target if active, paste selection (deleting temp buffer) with two newlines, and focus it
tmux copy-mode -q -t "$TARGET" 2>/dev/null || true
tmux load-buffer -b agent_input -
tmux paste-buffer -dp -t "$TARGET" -b agent_input
tmux send-keys -t "$TARGET" C-j C-j
tmux select-window -t "$TARGET"
tmux select-pane -t "$TARGET"
