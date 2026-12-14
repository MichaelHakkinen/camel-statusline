#!/usr/bin/env bash
# Frame renderer for camel-player.pl. Sleeps on stdin; wakes only when the
# player needs a frame it has not seen before. One request line in, one reply out.
#   F <now_ms> <track> <nsub> <skyv> <sid> <force>  -> "len fps xm step period t0 until\n" + full screen
#   R <now_ms> <track> <nsub> <skyv> <sid>          -> "len A B xm\n" + camel strip only
#   T <skyv> <A> <B>                                -> "len\n" + twinkling stars outside A..B
#   W <now_ms> <track> <nsub> - <sid>               -> "len\n" + every twinkling star cell (row col S T)
#   K <now_ms> <track> <nsub> - <sid>               -> "len\n" + sky/sand colours per column

source "$HOME/.claude/camel/camel-lib.sh"
EL=$'\e[K'
sky_key=""; last_key=""
declare -A FC=(); nfc=0

prep() {   # prep <now> <track> <nsub> <skyv> <sid>
  camel_read_state "$CAMEL_DIR/state-$5"
  camel_minutes
  local key="$(( MIN / 10 )).$2"                 # sky rebuilt every 10 minutes (same as the player)
  if [[ $key != "$sky_key" ]]; then sky_build "$2"; sky_key=$key; FC=(); nfc=0; last_key=""; fi
  SKYV=$4
  camel_subagents "$5"
  camel_scene "$1" "$2" "$NSUB" 1
  XM=${SPR[-1]#* }
}

reply() { printf '%s\n%s' "$1" "$2"; }

while IFS=' ' read -r cmd a1 a2 a3 a4 a5 a6; do
  case $cmd in
    F)
      prep "$a1" "$a2" "$a3" "$a4" "$a5"
      KEY+="|$SKYV"
      hdr="$WANT_FPS $XM $ASTEP $APER $AT0 $AUNTIL"
      if [[ $a6 != 1 && $KEY == "$last_key" ]]; then reply "0 $hdr" ""; continue; fi
      fk="$SKEY|$SKYV"; pic=${FC[$fk]}
      if [[ -z $pic ]]; then
        scene_render "$a2"
        pic=""; for (( r = 0; r < CH; r++ )); do pic+="${ROWS[r]}$EL"$'\n'; done
        pic+="$GROUND$EL"$'\n'
        (( nfc > 300 )) && { FC=(); nfc=0; }
        FC[$fk]=$pic; nfc=$(( nfc + 1 ))
      fi
      out=$'\e[H'"$pic$LABEL$EL"; last_key=$KEY
      reply "${#out} $hdr" "$out" ;;
    R)
      prep "$a1" "$a2" "$a3" "$a4" "$a5"
      first=${SPR[0]#* }; lst=${SPR[-1]}; nm=${lst% *}; lx=${lst#* }
      camel_load "$nm"; w="SW_$nm"
      A=$(( first - 6 )); B=$(( lx + ${!w} + 1 ))
      (( A < 0 )) && A=0; (( B > a2 )) && B=$a2
      if (( A >= B )); then reply "0 0 0 $XM" ""; continue; fi
      scene_render "$a2" "$A" "$B"
      out=""
      for (( r = 0; r < CH; r++ )); do out+=$'\e['"$(( r + 1 ));$(( A + 1 ))H${ROWS[r]}"; done
      out+=$'\e['"$(( CH + 1 ));$(( A + 1 ))H$GROUND"
      last_key=""
      reply "${#out} $A $B $XM" "$out" ;;
    T)
      out=""
      for t in "${TW[@]}"; do
        r=${t% *}; c=${t#* }
        (( c >= a2 && c < a3 )) && continue
        seg "$a1$r" "$c" $(( c + 1 )); out+=$'\e['"$(( r + 1 ));$(( c + 1 ))H$SEG"
      done
      [[ -n $out ]] && out+=$RST
      reply "${#out}" "$out" ;;
    W)                                           # all twinkling star cells: "row col cellS cellT"
      prep "$a1" "$a2" "$a3" S "$a5"
      out=""
      for t in "${TW[@]}"; do
        r=${t% *}; c=${t#* }
        seg "S$r" "$c" $(( c + 1 )); cs=$SEG; seg "T$r" "$c" $(( c + 1 ))
        out+="$r $c $cs $SEG"$'\n'
      done
      reply "${#out}" "$out" ;;
    K)                                           # sky + sand colours of every column, for the player
      prep "$a1" "$a2" "$a3" S "$a5"
      out=""
      for v in S T; do
        for (( r = 0; r < CH; r++ )); do
          line="$v $r"
          for (( c = 0; c < a2; c++ )); do
            t=${OV["$((2*r)),$c"]:-${SKYPX[2*r]}}; b=${OV["$((2*r+1)),$c"]:-${SKYPX[2*r+1]}}
            if [[ $v == T ]]; then t=${OV2["$((2*r)),$c"]:-$t}; b=${OV2["$((2*r+1)),$c"]:-$b}; fi
            line+=" $t $b"
          done
          out+="$line"$'\n'
        done
      done
      out+="G ${SAND_T[*]}"$'\n'"B ${SAND_B[*]}"$'\n'"P $SAND_P"$'\n'"X ${SKYPX[*]}"$'\n'
      reply "${#out}" "$out" ;;
    Q) exit 0 ;;
  esac
done
