#!/usr/bin/env bash
# HD camel engine, shared by statusline.sh and camel-watch.sh.
# - sprites: pre-rendered truecolor half-block cells (sprites/<frame>.sh)
# - sky + sand: built once a minute from the local time, stored run-length
#   compressed (a colour code only where the colour changes) with fixed-width
#   offset tables, so cutting any column range is a cheap substring.
# - no external commands in the per-frame path.

export LC_ALL=C   # byte strings: ~3x faster than a UTF-8 locale for this work
CAMEL_DIR="${CAMEL_DIR:-$HOME/.claude/camel}"
CW=40          # big camel width (columns)
CH=16          # scene height in rows (= 32 sky pixel rows): 2 rows of headroom over the camel
HR=$(( CH - 14 ))   # the camel sprites are 14 rows tall, bottom-aligned
RST=$'\e[0m'; BOLD=$'\e[1m'; DIM=$'\e[2m'
HB=$'\xe2\x96\x80'                                   # the half block
C_SKY=$'\e[38;2;140;200;255m'; C_GRN=$'\e[38;2;120;200;110m'; C_SAND=$'\e[38;2;228;192;132m'
C_WARN=$'\e[38;2;250;170;80m'; C_RED=$'\e[38;2;240;110;90m'

FAR=4000000000000000
camel_load() {   # camel_load <frame>   (sources each frame file once)
  local v="SW_$1"
  [[ -n ${!v+x} ]] || source "$CAMEL_DIR/sprites/$1.sh"
}

# ============================================================== sky & sand ===
camel_minutes() {   # local time -> MIN (CAMEL_TIME=HH:MM overrides, for previews)
  local hm
  if [[ -n $CAMEL_TIME ]]; then hm=$CAMEL_TIME; else printf -v hm '%(%H:%M)T' -1; fi
  MIN=$(( 10#${hm%:*} * 60 + 10#${hm#*:} ))
}

# keyframes: minute, top-of-sky rgb, horizon rgb
KF_M=(   0     270    330     390      480      960      1050     1110     1170    1440 )
KF_T=( "8 10 30" "8 10 30" "38 36 92" "88 136 210" "64 136 226" "64 136 226" "70 92 172" "48 34 88" "12 14 40" "8 10 30" )
KF_H=( "22 26 58" "22 26 58" "232 122 92" "250 192 142" "168 212 246" "168 212 246" "250 164 92" "226 92 72" "36 30 72" "22 26 58" )

_mix() {   # _mix "r g b" "r g b" t(0..1000) -> MIX="r;g;b"
  local a=($1) b=($2) t=$3 i
  for i in 0 1 2; do a[i]=$(( 10#${a[i]} )); b[i]=$(( 10#${b[i]} )); done
  MIX="$(( a[0] + (b[0]-a[0])*t/1000 ));$(( a[1] + (b[1]-a[1])*t/1000 ));$(( a[2] + (b[2]-a[2])*t/1000 ))"
}

# Strips: COMP_<n> (compressed cells), OFFS_<n> (5-digit byte offset per column,
# plus one past the end), SGIS_<n> (3-digit palette index of each column's colour).
# Shared palette SGP[] of colour codes.
_strip_begin() { _SC=""; _SO=""; _SI=""; _SL=0; _PF=""; _PB=""; }
_strip_cell() {    # _strip_cell <top rgb> <bottom rgb>
  local sg=$'\e[38;2;'"$1;48;2;$2m" idx code=""
  idx=${SGPI[$sg]}
  if [[ -z $idx ]]; then idx=${#SGP[@]}; SGP[idx]=$sg; SGPI[$sg]=$idx; fi
  _t=$(( 100000 + _SL )); _SO+=${_t:1}; _t=$(( 1000 + idx )); _SI+=${_t:1}
  # emit only the part of the colour that changed
  if [[ $1 != "$_PF" && $2 != "$_PB" ]]; then code=$sg
  elif [[ $1 != "$_PF" ]]; then code=$'\e[38;2;'"$1m"
  elif [[ $2 != "$_PB" ]]; then code=$'\e[48;2;'"$2m"; fi
  _PF=$1; _PB=$2
  _SC+=$code$HB; _SL=$(( _SL + ${#code} + 3 ))
}
_strip_end() {     # _strip_end <name>
  _t=$(( 100000 + _SL )); _SO+=${_t:1}
  printf -v "COMP_$1" '%s' "$_SC"; printf -v "OFFS_$1" '%s' "$_SO"; printf -v "SGIS_$1" '%s' "$_SI"
}

# seg <strip> <from col> <to col>  -> SEG (cells [from,to) of a strip)
seg() {
  SEG=""
  (( $3 > $2 )) || return 0
  local -n _c="COMP_$1" _o="OFFS_$1" _i="SGIS_$1"
  local a=$(( 10#${_o:$2*5:5} )) b=$(( 10#${_o:$3*5:5} ))
  SEG="${SGP[10#${_i:$2*3:3}]}${_c:a:b-a}"
}

# seg_ov <strip> <from> <to> [overlay key]  -> SEG with overlays spliced in
seg_ov() {
  local st=$1 a=$2 b=$3 out="" c
  local cols=${OVC[${4:-$st}]} ok=${4:-$st}
  if [[ -z $cols ]]; then seg "$st" "$a" "$b"; return; fi
  for c in $cols; do
    (( c < a || c >= b )) && continue
    seg "$st" "$a" "$c"; out+=$SEG${OVS["$ok,$c"]}; a=$(( c + 1 ))
  done
  seg "$st" "$a" "$b"; SEG=$out$SEG
}
ov() {   # ov <strip> <col> <cell string>   (add columns in increasing order per strip)
  OVC[$1]+=" $2"; OVS["$1,$2"]=$3
}

# sky_build <track>  -> sky strips S0..S13, sand strips GPL/GPR, BASE/BGT/BGB, SKYPX, OBJ
sky_build() {
  local track=$1 i t r c py k m=$MIN
  declare -gA SGPI=() OV=() OBJ=(); SGP=()
  for (( i = 0; i < ${#KF_M[@]} - 1; i++ )); do (( m < KF_M[i+1] )) && break; done
  t=$(( (m - KF_M[i]) * 1000 / (KF_M[i+1] - KF_M[i]) ))
  _mix "${KF_T[i]}" "${KF_T[i+1]}" "$t"; local top=${MIX//;/ }
  _mix "${KF_H[i]}" "${KF_H[i+1]}" "$t"; local hor=${MIX//;/ }
  for (( py = 0; py < 2 * CH; py++ )); do _mix "$top" "$hor" $(( py * 1000 / (2 * CH - 1) )); SKYPX[py]=$MIX; done
  if (( m < 300 || m >= 1170 )); then GLV=2; elif (( m < 420 || m >= 1020 )); then GLV=1; else GLV=0; fi
  OMIN=(); OMAX=()

  local night=0; (( m < 330 || m >= 1140 )) && night=1
  declare -gA OV2=(); TW=()
  if (( night )); then                       # stars; OV2 = the same sky with other stars dimmed
    local n=$(( track / 5 ))
    local hs=20261211
    for (( k = 0; k < n; k++ )); do                       # scattered, not in rows or lines
      hs=$(( (hs * 1103515245 + 12345) % 2147483648 )); c=$(( (hs >> 7) % track ))
      hs=$(( (hs * 1103515245 + 12345) % 2147483648 )); py=$(( (hs >> 9) % (2 * CH - 9) ))
      if (( k % 4 == 0 )); then OV["$py,$c"]="250;250;255"; else OV["$py,$c"]="170;175;215"; fi
      if (( k % 3 == 1 )); then OV2["$py,$c"]="90;95;140"; TW+=( "$(( py / 2 )) $c" ); fi
    done
  fi
  local f x y col                            # sun 06:00-18:00, moon 18:30-05:30
  if (( m >= 360 && m < 1080 )); then
    f=$(( (m - 360) * 1000 / 720 )); x=$(( 2 + f * (track - 8) / 1000 ))
    y=$(( 2 * CH - 5 - (2 * CH - 7) * 4 * f * (1000 - f) / 1000000 ))
    _mix "255 150 70" "255 238 160" $(( (24 - y) * 1000 / 22 )); _sun "$x" "$y" "$MIX"
  fi
  if (( m >= 1110 || m < 330 )); then
    f=$(( ((m - 1110 + 1440) % 1440) * 1000 / 660 )); x=$(( 2 + f * (track - 8) / 1000 ))
    y=$(( 2 * CH - 5 - (2 * CH - 7) * 4 * f * (1000 - f) / 1000000 ))
    _moon "$x" "$y"
  fi
  _mix "$hor" "150 112 72" 450; local dune=$MIX           # distant dunes
  _mix "$hor" "120 88 58" 600;  local dune2=$MIX
  for (( c = 0; c < track; c++ )); do
    local a=$(( c % 34 )) b=$(( c % 13 ))
    (( a > 17 )) && a=$(( 34 - a )); (( b > 6 )) && b=$(( 13 - b ))
    local h=$(( 1 + a * 3 / 17 + b / 4 ))
    OV["$(( 2*CH - h )),$c"]=$dune
    for (( py = 2 * CH - h + 1; py < 2 * CH; py++ )); do OV["$py,$c"]=$dune2; done
  done

  for (( r = 0; r < CH; r++ )); do           # sky rows -> compressed strips
    local tp=${SKYPX[2*r]} bt=${SKYPX[2*r+1]}
    BASE[r]=$'\e[38;2;'"$tp;48;2;$bt"m$HB
    BGT[r]=$'\e[48;2;'"$tp"m; BGB[r]=$'\e[48;2;'"$bt"m
    _strip_begin
    for (( c = 0; c < track; c++ )); do
      local u=${OV["$((2*r)),$c"]} d=${OV["$((2*r+1)),$c"]}
      _strip_cell "${u:-$tp}" "${d:-$bt}"
    done
    _strip_end "S$r"
    if (( night && r < 10 )); then           # twinkle variant of the star rows
      _strip_begin
      for (( c = 0; c < track; c++ )); do
        local u=${OV2["$((2*r)),$c"]:-${OV["$((2*r)),$c"]}} d=${OV2["$((2*r+1)),$c"]:-${OV["$((2*r+1)),$c"]}}
        _strip_cell "${u:-$tp}" "${d:-$bt}"
      done
      _strip_end "T$r"
    else                                     # no twinkle on this row (or daytime): same as S
      local _cs="COMP_S$r" _os="OFFS_S$r" _is="SGIS_S$r"
      printf -v "COMP_T$r" '%s' "${!_cs}"; printf -v "OFFS_T$r" '%s' "${!_os}"; printf -v "SGIS_T$r" '%s' "${!_is}"
    fi
  done

  local kk tr tg tb hh A B Dk Pp                 # sand, lit for the time of day
  case $GLV in 0) kk=100 tr=0 tg=0 tb=0 ;; 1) kk=78 tr=10 tg=-5 tb=-10 ;; *) kk=42 tr=0 tg=4 tb=22 ;; esac
  _lit() { local -a v=(${1//;/ }); LIT="$(( v[0]*kk/100+tr ));$(( v[1]*kk/100+tg ));$(( v[2]*kk/100+tb ))"; }
  _lit "228;192;132"; A=$LIT; _lit "214;175;112"; B=$LIT; _lit "196;156;96"; Dk=$LIT; _lit "170;128;78"; Pp=$LIT
  local -a gt gb
  SAND_T=(); SAND_B=(); SAND_P=$Pp
  for (( c = 0; c < track; c++ )); do
    hh=$(( (c * 2654435761) % 97 ))
    gt[c]=$A; (( hh < 9 )) && gt[c]=$B           # sparse ripples
    gb[c]=$B; (( hh > 90 )) && gb[c]=$Dk
  done
  SAND_T=( "${gt[@]}" ); SAND_B=( "${gb[@]}" )
  _strip_begin; for (( c = 0; c < track; c++ )); do _strip_cell "${gt[c]}" "${gb[c]}"; done; _strip_end GPL
  _strip_begin; for (( c = 0; c < track; c++ )); do
    if (( c % 6 == 1 || c % 6 == 2 )); then _strip_cell "$Pp" "${gb[c]}"; else _strip_cell "${gt[c]}" "${gb[c]}"; fi
  done; _strip_end GPR
  SKY_TRACK=$track
}

_shape() {   # _shape <x> <y> <rgb> rows...   '#' = pixel (sun/moon: also kept in OBJ)
  local x=$1 y=$2 c=$3 r=0 i line rr cc; shift 3
  for line in "$@"; do
    for (( i = 0; i < ${#line}; i++ )); do
      [[ ${line:i:1} == '#' ]] || continue
      OV["$((y+r)),$((x+i))"]=$c; OBJ["$((y+r)),$((x+i))"]=$c
      rr=$(( (y + r) / 2 )); cc=$(( x + i ))
      (( ${OMIN[rr]:-99999} > cc )) && OMIN[rr]=$cc
      (( ${OMAX[rr]:--1} < cc )) && OMAX[rr]=$cc
    done
    r=$(( r + 1 ))
  done
}
_sun() {
  local x=$1 y=$2 c=$3
  _mix "${SKYPX[y]//;/ }" "${c//;/ }" 450
  _shape $(( x - 1 )) $(( y - 1 )) "$MIX" "..####.." ".######." "########" "########" "########" "########" ".######." "..####.."
  _shape "$x" "$y" "$c" ".####." "######" "######" "######" "######" ".####."
}
_moon() {
  local x=$1 y=$2
  _mix "${SKYPX[y]//;/ }" "240 238 214" 220
  _shape "$x" "$y" "$MIX" ".####." "######" "######" "######" "######" ".####."
  _shape "$x" "$y" "244;240;212" ".###.." "##...." "##...." "##...." "##...." ".###.."
  OV["$((y+2)),$((x+1))"]="214;210;186"; OBJ["$((y+2)),$((x+1))"]="214;210;186"
}

# ================================================================ drawing ===
# Scene description (filled by camel_scene, or by hand):
#   SPR=( "frame x" ... )  sprites left to right, bottom-aligned, not overlapping
#   OVC/OVS overlays per strip (S0..S13, G), FP = hoof prints up to column
#   LABEL = text under the scene
scene_render() {   # scene_render <track> [A B]  -> ROWS[0..CH-1], GROUND  (columns A..B-1)
  local track=$1 A=${2:-0} B=${3:-$1} r i nm x w h off a b cur line mid cl c tp bt
  local -a names=() xs=()
  for i in "${SPR[@]}"; do names+=( "${i% *}" ); xs+=( "${i#* }" ); camel_load "${i% *}"; done
  ROWS=()
  for (( r = 0; r < CH; r++ )); do
    cur=$A; line=""
    for (( i = 0; i < ${#names[@]}; i++ )); do
      nm=${names[i]}; x=${xs[i]}
      local -n w="SW_$nm" h="SH_$nm"
      off=$(( CH - h ))
      (( r < off )) && { unset -n w h; continue; }
      a=$x; (( a < cur )) && a=$cur; (( a < 0 )) && a=0
      b=$(( x + w )); (( b > B )) && b=$B
      if (( a >= b )); then unset -n w h; continue; fi
      seg_ov "${SKYV:-S}$r" "$cur" "$a" "S$r"; line+=$SEG
      local -n cells="S_${nm}_$(( r - off ))"
      if (( 1 )); then
        # see-through pixels show exactly what is behind them (dunes, stars, sun, moon)
        mid=""
        for (( c = a; c < b; c++ )); do
          cl=${cells[c - x]}
          case $cl in
            '!') local -n _i="SGIS_${SKYV:-S}$r"; mid+=${SGP[10#${_i:c*3:3}]}$HB; unset -n _i ;;
            *@*) bt=${OBJ["$((2*r+1)),$c"]:-${OV["$((2*r+1)),$c"]:-${SKYPX[2*r+1]}}}; mid+=${cl/@/$'\e[48;2;'"$bt"m} ;;
            *+*) tp=${OBJ["$((2*r)),$c"]:-${OV["$((2*r)),$c"]:-${SKYPX[2*r]}}};       mid+=${cl/+/$'\e[48;2;'"$tp"m} ;;
            *)   mid+=$cl ;;
          esac
        done
      else
        if (( a == x && b == x + w )); then
          local -n z="Z_${nm}_$(( r - off ))"; mid=$z; unset -n z      # whole sprite row, pre-compressed
        else
          printf -v mid '%s' "${cells[@]:a-x:b-a}"
        fi
        mid=${mid//!/${BASE[r]}}; mid=${mid//:/$HB}; mid=${mid//@/${BGB[r]}}; mid=${mid//+/${BGT[r]}}
      fi
      unset -n cells w h
      line+=$mid; cur=$b
    done
    seg_ov "${SKYV:-S}$r" "$cur" "$B" "S$r"; line+=$SEG
    ROWS[r]=$line$RST
  done
  local fp=${FP:-0}; (( fp < 0 )) && fp=0; (( fp > track )) && fp=$track
  if (( A > 0 || B < track )); then
    (( fp < A )) && fp=$A; (( fp > B )) && fp=$B
    seg GPR "$A" "$fp"; GROUND=$SEG; seg GPL "$fp" "$B"; GROUND+=$SEG$RST
    return
  fi
  seg_ov GPR 0 "$fp"; GROUND=$SEG
  # ground overlays live on the plain strip key "G"
  if [[ -n ${OVC[G]} ]]; then
    local out="" s0=$fp
    for c in ${OVC[G]}; do (( c < s0 || c >= track )) && continue; seg GPL "$s0" "$c"; out+=$SEG${OVS["G,$c"]}; s0=$(( c + 1 )); done
    seg GPL "$s0" "$track"; GROUND+=$out$SEG$RST
  else
    seg GPL "$fp" "$track"; GROUND+=$SEG$RST
  fi
}

# ============================================================ the states ===
# State file (written by camel-hook.sh):  st since walked ev evt wake prev ts
#   st: working tool waiting asking compact idle error ratelimit
camel_read_state() {   # camel_read_state <file>
  st=idle; since=$EPOCHSECONDS; walked=0; ev=-; evt=0; wake=0; wf=0; sf=0
  [[ -f $1 ]] && read -r st since walked ev evt wake _ _ wf sf < "$1"
  wf=${wf:-0}; sf=${sf:-0}
  [[ -n $st ]] || st=idle
}

txt() { TXT="${BGB[$1]}$2$3$RST"; }   # one text cell on sky row $1, colour $2, char $3

# camel_scene <now_ms> <track> <subagents> <smooth 0|1>
# -> SPR, OVC/OVS, FP, LABEL, WANT_FPS, KEY
camel_scene() {
  local now=$1 track=$2 nsub=$3 smooth=$4
  local SPEED=$(( smooth ? 10 : 3 )) loop=$(( track + CW )) real x frame i k p r c
  local walking=0; [[ $st == working || $st == tool ]] && walking=1
  declare -gA OVC=() OVS=(); SPR=(); FP=0; WANT_FPS=10; LABEL=""; _palm_right=""
  ASTEP=0; APER=0; AT0=0; AUNTIL=0; ALT=const   # repeating animation cycle (0 = not repeating)
  if (( walking )); then real=$(( now - (since + walked) * 1000 - sf )); else real=$(( now - since * 1000 )); fi
  (( real < 0 )) && real=0
  local evage=$(( now - evt * 1000 ))

  # where the camel stands when it is not walking
  # a resting camel needs room: babies on its left (22 columns each), z's / bubble / palm on its right
  local nb=$nsub; (( nb > 3 )) && nb=3
  local rmax=$(( track - CW - 15 )); (( rmax < 0 )) && rmax=0
  local nbs=$nb; while (( nbs > 0 && 22 * nbs - 1 > rmax )); do nbs=$(( nbs - 1 )); done   # babies that fit
  local xlo=0; (( nbs > 0 )) && xlo=$(( 22 * nbs - 1 ))
  local xr=$(( ((walked * 1000 + wf) * SPEED / 1000) % loop - CW ))
  local xs=$xr; (( xs < xlo )) && xs=$xlo; (( xs > rmax )) && xs=$rmax; (( xs < xlo )) && xs=$xlo
  local wrapok=0                                 # 1 while walking: the family loops round the screen
  local baby=BS                                  # baby pose follows the mother
  local WAKE=1200; (( smooth )) || WAKE=1000

  if (( walking )) && (( wake && real < WAKE )); then           # getting up again
    k=$(( 3 - real * 4 / WAKE )); (( k < 0 )) && k=0
    frame="P$k"; x=$xs; baby=BL; LABEL="${C_GRN}waking up...$RST"
  elif (( walking )); then
    wrapok=1
    local wms=$(( walked * 1000 + wf + real - (wake ? WAKE : 0) ))
    local fsub=$(( wms * SPEED * 3 / 1000 ))
    x=$(( (wms * SPEED / 1000) % loop - CW ))
    (( smooth )) && x=$(( (fsub / 3) % loop - CW ))
    local step=$(( smooth ? (x + CW) % 8 : (wms / 1000 * 2) % 8 ))
    local li=$(( ((x + CW) * 3 + fsub % 3) % 24 )) bi=$(( (((x + CW) * 3 + fsub % 3) / 2) % 12 ))
    local el=$(( real / 1000 ))
    if (( ! smooth )); then
      local g=$loop a3=3 tmp; while (( a3 )); do tmp=$(( g % a3 )); g=$a3; a3=$tmp; done
      local per=$(( loop / g )); (( per % 4 )) && per=$(( per * (per % 2 ? 4 : 2) ))
      ASTEP=1000; APER=$(( per * 1000 )); AT0=$(( since * 1000 + (wake ? WAKE : 0) )); AUNTIL=$FAR; ALT=timer
    fi
    if [[ $ev == stumble ]] && (( evage < 900 )); then
      frame=P2; LABEL="${C_RED}oops - a tool failed$RST"; ASTEP=0
    elif [[ $st == tool ]]; then
      frame="H$step"; (( smooth )) && frame="HH$li"; LABEL="$BOLD${C_GRN}busy with a tool...$RST"; ALT=const
      # dust puffs kicked up behind the hooves
      p=$(( smooth ? (x + CW) % 3 : (wms / 1000) % 3 ))
      (( x - 2 - p >= 0 )) && { txt $(( CH - 1 )) "$C_SAND" "."; ov "S$(( CH - 1 ))" $(( x - 2 - p )) "$TXT"; }
      (( x - 1 >= 0 && p != 1 )) && { txt $(( CH - 2 )) "$C_SAND" "'"; ov "S$(( CH - 2 ))" $(( x - 1 )) "$TXT"; }
    else
      frame="W$step"; (( smooth )) && frame="WW$li"; printf -v LABEL '%s %d:%02d' "$BOLD${C_GRN}trekking...$RST" $(( el / 60 )) $(( el % 60 ))
    fi
    baby="B$(( step % 4 ))"; (( smooth )) && baby="BB$bi"
    FP=$(( x + 6 ))
  else
    x=$xs; FP=$(( x + 6 ))
    case $st in
      waiting)                                   # needs permission: stands, looks up, "?"
        frame=P0; (( now % 3200 < 200 )) && frame=PB
        _bubble $(( x + CW + 2 )) "?"
        ASTEP=200; APER=3200; AUNTIL=$FAR
        LABEL="${C_WARN}needs your permission$RST"; WANT_FPS=$(( smooth ? 5 : 1 )) ;;
      asking)                                    # question for you: taps a hoof
        frame=P0; (( (now / 400) % 2 )) && frame=PT
        _bubble $(( x + CW + 2 )) "."
        ASTEP=400; APER=800; AUNTIL=$FAR
        LABEL="${C_WARN}waiting for your answer...$RST"; WANT_FPS=$(( smooth ? 3 : 1 )) ;;
      compact)                                   # repacking the saddle bags
        frame="K$(( (now / 250) % 4 ))"; ASTEP=250; APER=1000; AUNTIL=$FAR
        LABEL="${C_SAND}packing memories (compacting)...$RST"; WANT_FPS=$(( smooth ? 4 : 1 )) ;;
      error)
        if (( real < 30000 )); then              # sandstorm: hunker down, sand blows past
          frame=P3; baby=BL; LABEL="${C_RED}API error - waiting out a sandstorm$RST"
          _storm "$now" "$track"; WANT_FPS=$(( smooth ? 6 : 1 ))
        else
          _sleep_seq 3000 "${C_RED}stopped after an API error$RST"
        fi ;;
      ratelimit)                                 # resting at an oasis
        # palm on the left if there is room (the z's float up on the right), else past the z's
        local px=-999
        if (( nbs == 0 && x - 20 >= 0 )); then px=$(( x - 20 ))
        elif (( x + CW + 16 + 16 <= track )); then px=$(( x + CW + 16 )); fi
        _sleep_seq "$real" "${C_SKY}rate limited - resting at the oasis$RST"
        (( smooth )) || ASTEP=0
        if (( px != -999 )); then
          if (( px < x )); then SPR=( "PALM$(( (now / 900) % 2 )) $px" ); else _palm_right=$px; fi
          _pool $(( px - 2 )) $(( px + 15 )) "$track"; FP=$(( px - 3 ))
        fi ;;
      *)                                         # idle (Stop) / interrupted (Esc)
        local rr=$real lab=""
        if [[ $ev == interrupt ]] && (( evage < 4000 )); then rr=$(( real + 1100 )); lab="${C_WARN}stopped (interrupted)$RST"; fi
        _sleep_seq "$rr" "$lab"
        [[ -n $lab ]] && (( AUNTIL > evt * 1000 + 4000 )) && AUNTIL=$(( evt * 1000 + 4000 )) ;;
    esac
  fi

  # babies (one per running subagent, max 3) trail behind the mother, 22 columns apart.
  # A new one walks in from the left edge (2.5x the mother's speed) until it reaches its place.
  # While walking, the family loops round the screen like a caravan: when the mother leaves on
  # the right and comes back on the left, the babies keep walking out on the right (a baby is
  # never switched off while it is on screen). The mother's own position never depends on how
  # many babies there are, so helpers starting or stopping cannot make her jump.
  if (( wrapok )); then   # walking: only as many babies as fit in the loop without catching up with the mother
    while (( nb > 0 && track <= 22 * nb + 2 )); do nb=$(( nb - 1 )); done
  else nb=$nbs; fi
  local -a pre=() bxs=() bfs=()
  local prevx=$(( x + 1 )) entering=0 slot bx bf sp dt ex young=0
  for (( i = 1; i <= nb; i++ )); do
    slot=$(( prevx - 22 )); bx=$slot; bf=$baby
    sp=${SUBT[i-1]:-0}; dt=0
    (( sp > 0 )) && { dt=$(( now - sp )); (( dt < 0 )) && dt=0; }
    if (( wrapok && slot < -39 )); then            # behind the left edge: it is still leaving on the right
      if (( sp == 0 || dt * SPEED > (x + CW) * 1000 )); then slot=$(( slot + loop )); bx=$slot
      else young=1; fi                             # started during this lap: it walks in from the left instead
    fi
    if (( sp > 0 )); then
      ex=$(( -20 + dt * 25 / 1000 ))
      if (( ex < slot )); then
        bx=$ex; entering=1
        if (( smooth )); then bf="BB$(( (dt * 75 / 2000) % 12 ))"; else bf="B$(( (dt / 500) % 4 ))"; fi
      fi
    fi
    bxs[i]=$bx; bfs[i]=$bf; prevx=$bx
  done
  for (( i = nb; i >= 1; i-- )); do pre+=( "${bfs[i]} ${bxs[i]}" ); done
  if (( entering || young )); then ASTEP=0; (( smooth )) && WANT_FPS=15; fi
  SPR=( "${pre[@]}" "${SPR[@]}" "$frame $x" )
  [[ -n $_palm_right ]] && { SPR+=( "PALM$(( (now / 900) % 2 )) $_palm_right" ); _palm_right=""; }
  if (( nsub == 1 )); then LABEL+=" $DIM+1 helper$RST"; elif (( nsub > 1 )); then LABEL+=" $DIM+$nsub helpers$RST"; fi
  # scene_render draws left to right: a baby that looped round to the right edge goes after the mother
  local _t _j
  for (( i = 1; i < ${#SPR[@]}; i++ )); do
    _t=${SPR[i]}; _j=$(( i - 1 ))
    while (( _j >= 0 )) && (( ${SPR[_j]#* } > ${_t#* } )); do SPR[_j+1]=${SPR[_j]}; _j=$(( _j - 1 )); done
    SPR[_j+1]=$_t
  done
  SKEY="${SPR[*]}|${OVS[*]}|$FP"; KEY="$SKEY|$LABEL"
}

_sleep_seq() {   # _sleep_seq <ms since lying down> <label or ''>   (uses x, now, smooth)
  local t=$1 n
  if   (( t <  500 )); then n=0
  elif (( t < 1100 )); then n=1
  elif (( t < 1900 )); then n=2
  elif (( t < 2800 )); then n=3
  else n=4; fi
  (( ! smooth )) && { n=$(( t / 1000 )); (( n > 4 )) && n=4; }
  frame="P$n"; (( n >= 3 )) && baby=BL
  LABEL=${2:-"${C_SAND}lying down...$RST"}
  WANT_FPS=$(( smooth ? 10 : 1 ))
  if (( n == 4 )); then
    [[ -z $2 ]] && LABEL="${C_SKY}sleeping... zzz$RST"
    local deep=0; (( t > 600000 )) && deep=1
    WANT_FPS=$(( smooth ? (deep ? 1 : 10) : 1 ))
    if (( deep )); then ASTEP=$FAR; APER=$FAR; AUNTIL=$FAR       # one still picture
    elif (( smooth )); then ASTEP=100; APER=3600; AUNTIL=$(( now - t + 600001 ))
    else ASTEP=1000; APER=3000; AUNTIL=$(( now - t + 600001 )); fi
    local k p tt=$now; (( deep )) && tt=0                 # deep sleep: z's hold still
    (( smooth )) || tt=$(( now / 1000 * 1000 ))
    local -a zs=()
    for k in 0 1 2; do
      if (( smooth )); then p=$(( (tt / 100 + k * 12) % 36 ))
      else p=$(( ((tt / 1000) % 3 + k) % 3 * 12 )); fi
      zs+=( "$(( x + CW + 2 + p / 5 )) $(( (2 * CH - 13) - p * (2 * CH - 13) / 36 )) $(( p / 12 ))" )
    done
    _zpix "${zs[@]}"
  fi
}

# _zpix "col pixel_row size" ...   pixel-art z's (size 0 small .. 2 big) as sky overlays
ZG0=( "###" "..#" ".#." "###" )
ZG1=( "####" "..#." ".#.." "####" )
ZG2=( "#####" "...#." "..#.." ".#..." "#####" )
_zpix() {
  local -A zp=() rows=()
  local z cx py sz i j line g cmin=99999 cmax=-1
  for z in "$@"; do
    read -r cx py sz <<< "$z"
    local -n g="ZG$sz"
    for (( j = 0; j < ${#g[@]}; j++ )); do
      line=${g[j]}
      for (( i = 0; i < ${#line}; i++ )); do
        [[ ${line:i:1} == '#' ]] || continue
        zp["$(( py + j )),$(( cx + i ))"]=1; rows[$(( (py + j) / 2 ))]=1
        (( cx + i < cmin )) && cmin=$(( cx + i )); (( cx + i > cmax )) && cmax=$(( cx + i ))
      done
    done
    unset -n g
  done
  local r c t b ZC="242;246;255"
  for r in "${!rows[@]}"; do
    (( r < 0 || r >= CH )) && continue
    for (( c = cmin; c <= cmax; c++ )); do
      [[ -n ${zp["$((2*r)),$c"]}${zp["$((2*r+1)),$c"]} ]] || continue
      if [[ -n ${zp["$((2*r)),$c"]} ]]; then t=$ZC; else t=${OBJ["$((2*r)),$c"]:-${OV["$((2*r)),$c"]:-${SKYPX[2*r]}}}; fi
      if [[ -n ${zp["$((2*r+1)),$c"]} ]]; then b=$ZC; else b=${OBJ["$((2*r+1)),$c"]:-${OV["$((2*r+1)),$c"]:-${SKYPX[2*r+1]}}}; fi
      ov "S$r" "$c" $'\e[38;2;'"$t;48;2;$b"m$HB$RST
    done
  done
}

_bubble() {      # little white speech bubble with a character, right of the head
  local c=$1 ch=$2 W=$'\e[38;2;250;250;245m' INK=$'\e[38;2;60;60;80m' BGW=$'\e[48;2;250;250;245m'
  local r0=$HR r1=$(( HR + 1 )) r2=$(( HR + 2 ))             # level with the head
  ov "S$r0" "$c" "${BGT[r0]}$W"$'\xe2\x96\x84'"$RST"; ov "S$r0" $(( c + 1 )) "${BGT[r0]}$W"$'\xe2\x96\x84'"$RST"; ov "S$r0" $(( c + 2 )) "${BGT[r0]}$W"$'\xe2\x96\x84'"$RST"
  ov "S$r1" "$c" "$BGW $RST"; ov "S$r1" $(( c + 1 )) "$BGW$INK$BOLD$ch$RST"; ov "S$r1" $(( c + 2 )) "$BGW $RST"
  ov "S$r2" "$c" "${BGB[r2]}$W$HB$RST"
}

_storm() {       # streaks of sand blowing right to left across the sky
  local now=$1 track=$2 r k c n=$(( track / 7 )) ch
  local -a S=( '-' '~' '.' '-' '`' )
  for (( r = 1; r < CH; r++ )); do
    local -a cs=()
    for (( k = r; k < n; k += 3 )); do
      c=$(( ( (k * 53 + r * 17) - now / 40 * (1 + k % 3) ) % track )); (( c < 0 )) && c=$(( c + track ))
      cs[c]=${S[(k + r) % 5]}
    done
    for c in "${!cs[@]}"; do txt "$r" $'\e[38;2;236;196;140m' "${cs[c]}"; ov "S$r" "$c" "$TXT"; done
  done
}

_pool() {        # oasis water on the sand row
  local a=$1 b=$2 track=$3 c
  (( a < 0 )) && a=0; (( b > track )) && b=$track
  for (( c = a; c < b; c++ )); do
    if (( c == a || c == b - 1 )); then ov G "$c" $'\e[38;2;96;170;200;48;2;196;156;96m\xe2\x96\x84'
    else ov G "$c" $'\e[38;2;120;196;226;48;2;64;132;176m'"$HB"; fi
  done
}

camel_subagents() {   # camel_subagents <session id> -> NSUB, SUBT (start times in ms, oldest first)
  local f t i j; NSUB=0; SUBT=()
  for f in "$CAMEL_DIR"/sub-"$1"-*; do
    [[ -e $f ]] || continue
    t=0; IFS= read -r t < "$f"; [[ $t =~ ^[0-9]+$ ]] || t=0
    SUBT+=( "$t" ); NSUB=$(( NSUB + 1 ))
  done
  for (( i = 1; i < NSUB; i++ )); do
    t=${SUBT[i]}; j=$(( i - 1 ))
    while (( j >= 0 && SUBT[j] > t )); do SUBT[j+1]=${SUBT[j]}; j=$(( j - 1 )); done
    SUBT[j+1]=$t
  done
}
