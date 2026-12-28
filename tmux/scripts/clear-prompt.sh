#!/bin/sh
# Clear the currently filled Antigravity CLI prompt (single-line, wrapped, or multi-line).

PANE_ID="$1"
[ -n "$PANE_ID" ] || exit 0

# Exit copy-mode if active so keystrokes reach agy instead of scrolling history
tmux copy-mode -q -t "$PANE_ID" 2>/dev/null || true

DIV="────────────────────"

# Inspect prompt box around cursor; prints "empty", "outside", or a state fingerprint
inspect_prompt() {
  pos=$(tmux display-message -p -t "$PANE_ID" "#{pane_in_mode} #{cursor_x} #{cursor_y}" 2>/dev/null) || { echo "outside"; return; }
  set -- $pos
  in_mode="$1"; cx="$2"; cy="$3"
  if [ "$in_mode" != "0" ] || [ -z "$cx" ] || [ -z "$cy" ]; then
    echo "outside"
    return
  fi

  tmux capture-pane -p -t "$PANE_ID" 2>/dev/null | awk -v cx="$cx" -v cy="$cy" -v div="$DIV" '
    { lines[NR - 1] = $0 }
    END {
      top = -1; bot = -1
      for (i = cy - 1; i >= 0; i--) {
        if (index(lines[i], div) == 1) { top = i; break }
      }
      for (i = cy + 1; i < NR; i++) {
        if (index(lines[i], div) == 1 || index(lines[i], "esc to cancel") > 0) { bot = i; break }
      }
      if (top < 0 || bot < 0) { print "outside"; exit }

      count = bot - top - 1
      first = lines[top + 1]
      sub(/[[:space:]]+$/, "", first)
      if (count == 1 && first == ">" && cx + 0 <= 2) {
        print "empty"; exit
      }
      # Fingerprint all visible prompt lines + cursor to detect redraw progress
      fp = count ":" cx ":" cy
      for (i = top + 1; i < bot; i++) {
        l = lines[i]
        sub(/[[:space:]]+$/, "", l)
        fp = fp "\x1f" l
      }
      print fp
    }
  '
}

state=$(inspect_prompt)
i=0
while [ "$i" -lt 60 ]; do
  case "$state" in
    ""|empty|outside) exit 0 ;;
  esac

  # Jump to end of prompt, delete current line to start, and remove preceding newline
  tmux send-keys -t "$PANE_ID" C-End C-e C-u BSpace 2>/dev/null || exit 0

  # Poll briefly for agy to redraw before declaring a stall
  prev="$state"
  wait_i=0
  while [ "$wait_i" -lt 6 ]; do
    sleep 0.03
    state=$(inspect_prompt)
    [ "$state" != "$prev" ] && break
    wait_i=$((wait_i + 1))
  done
  [ "$state" = "$prev" ] && exit 0

  i=$((i + 1))
done
