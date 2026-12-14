#!/usr/bin/env bash
# Smooth camel animator. Run it in its own terminal tab or split pane:
#     bash ~/.claude/camel/camel-watch.sh
# Uses the lightweight perl player when perl is available (Git Bash, macOS and
# Linux ship it); otherwise falls back to the pure-bash animator.
d="$HOME/.claude/camel"
if command -v perl >/dev/null 2>&1 && perl -MIPC::Open2 -MTime::HiRes -e1 2>/dev/null; then
  exec perl "$d/camel-player.pl"
fi
exec bash "$d/camel-watch-bash.sh"
