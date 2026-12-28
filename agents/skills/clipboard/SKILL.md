---
name: clipboard
description: Copy text into the user's Android clipboard using clip.
---

# Clipboard

Pipe text via stdin to `clip` (never copy secrets).

```bash
printf '%s' 'text' | clip       # single line (no trailing newline)
clip <<'EOF'                    # multi-line
line 1
line 2
EOF
```

If `clip` fails, print the text in chat instead.
