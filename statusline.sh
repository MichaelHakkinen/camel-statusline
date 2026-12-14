#!/usr/bin/env bash
# HD camel status line for Claude Code (run by Claude Code about once a second).
# Fast path: the animation repeats on a cycle, so each frame of the cycle is
# rendered once into a small cache file and afterwards just read back - bash
# builtins only, no extra processes, no engine loaded.

IFS= read -rd '' input
re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
re_model='"display_name"[[:space:]]*:[[:space:]]*"([^"]*)"'
sid=""; model=""
[[ $input =~ $re_sid ]] && sid=${BASH_REMATCH[1]}
[[ $input =~ $re_model ]] && model=${BASH_REMATCH[1]}
sid=${sid:-default}; sid=${sid//[^A-Za-z0-9_-]/}

dir="$HOME/.claude/camel"
line=""; [[ -f $dir/state-$sid ]] && IFS= read -r line < "$dir/state-$sid"
nsub=0; for f in "$dir"/sub-"$sid"-*; do [[ -e $f ]] && nsub=$(( nsub + 1 )); done
W=${COLUMNS:-100}; track=$(( W - 6 ));   # a little spare so Claude Code never wraps it
(( track < 20 )) && track=20
if [[ -n $CAMEL_TIME ]]; then hm=$CAMEL_TIME; else printf -v hm '%(%H:%M)T' -1; fi
MIN=$(( 10#${hm%:*} * 60 + 10#${hm#*:} ))
now=$(( EPOCHSECONDS * 1000 ))
key="$line|$track|$nsub|$(( MIN / 5 ))|$model"

# ---------------------------------------------------------------- fast path
plan="$dir/plan-$sid"
if [[ -z $CAMEL_NOCACHE && -f $plan ]] && IFS=$'\t' read -r pgen pkey astep aper at0 auntil alt plabel < "$plan" \
   && [[ $pkey == "$key" ]] && (( astep > 0 && now < auntil )); then
  ph=$(( ((now - at0) / astep) % (aper / astep) ))
  if [[ -f $dir/sl-$sid-$pgen-$ph ]]; then
    IFS= read -rd '' pic < "$dir/sl-$sid-$pgen-$ph"
    if [[ $alt == timer ]]; then                  # walking: the label carries a clock
      lf=( $line ); el=$(( EPOCHSECONDS - lf[1] - lf[2] )); (( el < 0 )) && el=0
      printf -v plabel '\e[1m\e[38;2;120;200;110mtrekking...\e[0m %d:%02d%s' $(( el / 60 )) $(( el % 60 )) "$plabel"
    fi
    printf '%s%s\n' "$pic" "$plabel"
    exit 0
  fi
fi

# ---------------------------------------------------------------- slow path
source "$dir/camel-lib.sh"
camel_read_state "$CAMEL_DIR/state-$sid"
CAMEL_SEC=0
cache="$CAMEL_DIR/sky-cache-$track"
if [[ -f $cache ]] && read -r stamp < "$cache" && [[ $stamp == "# $(( MIN / 5 ))" ]]; then
  source "$cache"
else
  sky_build "$track"
  { echo "# $(( MIN / 5 ))"
    declare -p BASE BGT BGB SKYPX OBJ OV OMIN OMAX SGP GLV SKY_TRACK
    for (( r = 0; r < CH; r++ )); do declare -p "COMP_S$r" "OFFS_S$r" "SGIS_S$r"; done
    declare -p COMP_GPL OFFS_GPL SGIS_GPL COMP_GPR OFFS_GPR SGIS_GPR
  } > "$cache.$$" && mv -f "$cache.$$" "$cache"
fi

camel_subagents "$sid"
camel_scene "$now" "$track" "$nsub" 0
scene_render "$track"
printf -v pic '%s\n' "${ROWS[@]}" "$GROUND"
tail=" ${DIM}${model:+[$model]}$RST"
printf '%s%s%s\n' "$pic" "$LABEL" "$tail"

# remember this frame of the cycle for next time
if [[ -z $CAMEL_NOCACHE ]] && (( ASTEP > 0 && now < AUNTIL )); then
  gen=0
  if [[ -f $plan ]] && IFS=$'\t' read -r pgen pkey _ < "$plan"; then
    gen=$pgen
    if [[ $pkey != "$key" ]]; then                # new cycle: drop the old frames
      gen=$(( pgen + 1 ))
      old=( "$dir"/sl-"$sid"-"$pgen"-* ); [[ -e ${old[0]} ]] && rm -f "${old[@]}"
    fi
  fi
  suffix=""; (( nsub == 1 )) && suffix=" $DIM+1 helper$RST"; (( nsub > 1 )) && suffix=" $DIM+$nsub helpers$RST"
  if [[ $ALT == timer ]]; then plabel="$suffix$tail"; else plabel="$LABEL$tail"; fi
  ph=$(( ((now - AT0) / ASTEP) % (APER / ASTEP) ))
  printf '%s' "$pic" > "$dir/sl-$sid-$gen-$ph.$$" && mv -f "$dir/sl-$sid-$gen-$ph.$$" "$dir/sl-$sid-$gen-$ph"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$gen" "$key" "$ASTEP" "$APER" "$AT0" "$AUNTIL" "$ALT" "$plabel" > "$plan"
fi
