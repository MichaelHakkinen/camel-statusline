#!/usr/bin/env bash
# Tour of every camel state (about 1 minute). Runs the smooth animator and drives
# a pretend session through: walk, tool use, failed tool, permission, question,
# helpers, compacting, sandstorm, oasis, interrupt, sleep.  Ctrl+C to stop.
dir="$HOME/.claude/camel"; f="$dir/state-zz-demo"
cleanup() { kill "$wpid" 2>/dev/null; rm -f "$f" "$dir"/sub-zz-demo-*; printf '\e[?25h\e[0m\n'; exit 0; }
trap cleanup INT TERM EXIT
put() { local n=$EPOCHSECONDS; printf '%s %s %s %s %s %s idle %s\n' "$1" "$2" "$3" "${4:--}" "${5:-0}" "${6:-0}" "${EPOCHREALTIME/[.,]/}" > "$f"; }
w=0; put idle $EPOCHSECONDS 0
bash "$dir/camel-watch.sh" & wpid=$!
step() { read -rt "$1" <> <(:) || true; }
n() { echo $EPOCHSECONDS; }
put working $(( $(n) - w )) $w 0 0 1; step 6; w=$(( w + 5 ))
put tool $(( $(n) - w )) $w; step 4; w=$(( w + 4 ))
put working $(( $(n) - w )) $w stumble $(n); step 3; w=$(( w + 3 ))
put waiting $(n) $w; step 4
put asking $(n) $w; step 4
ms=$(( ${EPOCHREALTIME/[.,]/} / 1000 )); printf %s "$ms" > "$dir/sub-zz-demo-a"; printf %s "$(( ms + 1500 ))" > "$dir/sub-zz-demo-b"
put working $(( $(n) - w )) $w; step 11; w=$(( w + 11 ))
rm -f "$dir"/sub-zz-demo-*
put compact $(n) $w; step 4
put error $(n) $w; step 6
put ratelimit $(n) $w; step 6
put working $(( $(n) - w )) $w 0 0 1; step 4; w=$(( w + 3 ))
put idle $(n) $w interrupt $(n); step 8
