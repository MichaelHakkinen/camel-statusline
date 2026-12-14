#!/usr/bin/env bash
# Smooth HD camel animator. Run it in its own terminal tab or split pane:
#     bash ~/.claude/camel/camel-watch-bash.sh   (fallback when perl is missing)
# Follows the most recently active Claude Code session. Ctrl+C to quit.
# Frame rate adapts to what is on screen (10 fps walking, 3 asleep, 1 in deep
# sleep) and a frame that would look identical to the last one is not drawn.

source "$HOME/.claude/camel/camel-lib.sh"
shopt -s nullglob

exec {NAPFD}<> <(:)                          # builtin sleep: no processes per frame
nap() { read -rt "$1" -u "$NAPFD"; }

declare -A FC=(); nfc=0                       # frame cache: identical scenes are drawn once
cols=100
resize() { cols=${CAMEL_COLS:-$(tput cols 2>/dev/null || echo 100)}; printf '\e[2J'; last_key=""; FC=(); nfc=0; }
cleanup() { printf '\e[?25h%s\n' "$RST"; exit 0; }
trap resize WINCH
trap cleanup INT TERM EXIT
resize
printf '\e[?25l'
EL=$'\e[K'
tick=0; newest=""; sky_key=""; last_key=""; sid=default

while :; do
  if (( tick % 10 == 0 )); then              # newest session + subagents, about once a second
    newest=""
    for f in "$CAMEL_DIR"/state-*; do [[ -z $newest || $f -nt $newest ]] && newest=$f; done
    sid=${newest##*/state-}
    camel_subagents "$sid"
    [[ -z $CAMEL_COLS ]] && (( tick % 30 == 0 )) && { c2=$(tput cols 2>/dev/null) && [[ $c2 != "$cols" ]] && resize; }
  fi
  tick=$(( tick + 1 ))

  camel_read_state "$newest"
  now=${EPOCHREALTIME/[.,]/}; now=$(( now / 1000 ))
  track=$(( cols - 1 )); (( track < 20 )) && track=20

  camel_minutes
  deep=0; [[ $st == idle ]] && (( now - since * 1000 > 600000 )) && deep=1
  key="$MIN.$track"                          # the sky is rebuilt once a minute
  [[ $key != "$sky_key" ]] && { sky_build "$track"; sky_key=$key; last_key=""; FC=(); nfc=0; }
  SKYV=S                                     # stars twinkle by switching between two
  if (( MIN < 330 || MIN >= 1140 )) && (( (EPOCHSECONDS / (deep ? 30 : 2)) % 2 )); then SKYV=T; fi   # pre-built skies

  camel_scene "$now" "$track" "$NSUB" 1
  KEY+="|$SKYV"
  if [[ "$KEY" != "$last_key" ]]; then       # draw only when something visible changed
    fkey="$SKEY|$SKYV"                       # the picture, without the label text
    pic=${FC[$fkey]}
    if [[ -z $pic ]]; then
      scene_render "$track"
      pic=""
      for (( r = 0; r < CH; r++ )); do pic+="${ROWS[r]}$EL"$'\n'; done
      pic+="$GROUND$EL"$'\n'
      (( nfc > 400 )) && { FC=(); nfc=0; }
      FC[$fkey]=$pic; nfc=$(( nfc + 1 ))
    fi
    printf '%s' $'\e[H'"$pic$LABEL$EL"
    last_key=$KEY
  fi

  ms=$(( 1000 / WANT_FPS ))
  printf -v d '%d.%03d' $(( ms / 1000 )) $(( ms % 1000 ))
  nap "$d"
done
