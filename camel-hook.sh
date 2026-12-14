#!/usr/bin/env bash
# Claude Code hook -> camel state.   Usage: camel-hook.sh <event>
# Events: start prompt stop interrupt apifail permission pretool posttool toolfail
#         compact compacted substart substop ask
# State line: st since walked ev evt wake prev ts
# Pure bash builtins on the hot path (no extra processes). Safe to run with
# "async": true: a timestamp guard drops updates that arrive out of order.

ev_in=${1:-stop}
IFS= read -rd '' input
ts=${EPOCHREALTIME/[.,]/}
now=$EPOCHSECONDS
re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
[[ $input =~ $re_sid ]] && sid=${BASH_REMATCH[1]}
sid=${sid:-default}
dir="$HOME/.claude/camel"
[[ -d $dir ]] || mkdir -p "$dir"
f="$dir/state-$sid"

st=idle; since=$now; walked=0; ev=-; evt=0; wake=0; prev=idle; ots=0; wf=0; sf=0
[[ -f $f ]] && read -r st since walked ev evt wake prev ots wf sf < "$f"
wf=${wf:-0}; sf=${sf:-0}; nowms=$(( ts / 1000 ))   # wf: ms part of the walked time, sf: ms part of the segment start
(( ts > ${ots:-0} )) || exit 0          # an older, delayed event: ignore

is_walk() { [[ $1 == working || $1 == tool ]]; }
is_lying() { [[ $1 == idle || $1 == error || $1 == ratelimit ]]; }

go() {   # go <new state>
  local new=$1
  if is_walk "$new"; then
    if ! is_walk "$st"; then
      since=$(( nowms / 1000 - walked )); sf=$(( nowms % 1000 )); wake=0; is_lying "$st" && wake=1
    fi
  else
    if is_walk "$st"; then                         # the camel stops exactly where it was (millisecond precision)
      local tot=$(( walked * 1000 + wf + nowms - (since + walked) * 1000 - sf ))
      walked=$(( tot / 1000 )); wf=$(( tot % 1000 ))
    fi
    [[ $new != "$st" ]] && since=$now
  fi
  prev=$st; st=$new
}

in_turn() { [[ $st == working || $st == tool || $st == waiting || $st == asking || $st == compact ]]; }

case $ev_in in
  start)
    st=idle; since=$now; walked=0; wf=0; sf=0; ev=-; wake=0
    for s in "$dir"/sub-"$sid"-*; do [[ -e $s ]] && rm -f "$s"; done
    find "$dir" -maxdepth 1 \( -name 'state-*' -o -name 'sub-*' -o -name 'sky-cache-*' -o -name 'plan-*' -o -name 'sl-*' \) -mtime +7 -delete 2>/dev/null ;;
  prompt)     go working; ev=- ;;
  stop)       go idle ;;
  interrupt)  go idle; ev=interrupt; evt=$now ;;
  apifail)    if [[ $input == *rate_limit* ]]; then go ratelimit; else go error; fi ;;
  permission) in_turn && go waiting ;;
  ask)        in_turn && go asking ;;
  pretool)
    in_turn || exit 0
    re_tool='"tool_name"[[:space:]]*:[[:space:]]*"([^"]*)"'
    [[ $input =~ $re_tool ]] && tool=${BASH_REMATCH[1]}
    if [[ $tool == AskUserQuestion ]]; then go asking; else go tool; fi ;;
  posttool)   in_turn && go working ;;
  toolfail)   in_turn && { go working; ev=stumble; evt=$now; } ;;
  compact)    keep=$st; go compact; prev=$keep ;;
  compacted)  [[ $st == compact ]] && { back=$prev; [[ -z $back || $back == compact ]] && back=idle; go "$back"; } ;;
  substart|substop)
    re_aid='"agent_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
    aid=""; [[ $input =~ $re_aid ]] && aid=${BASH_REMATCH[1]//[^A-Za-z0-9_-]/}
    if [[ $ev_in == substart ]]; then
      printf '%s' "$(( ts / 1000 ))" > "$dir/sub-$sid-${aid:-$ts}"     # start time: the baby walks in from the left
    else
      if [[ -n $aid && -e $dir/sub-$sid-$aid ]]; then rm -f "$dir/sub-$sid-$aid"
      else for s in "$dir"/sub-"$sid"-*; do [[ -e $s ]] && { rm -f "$s"; break; }; done; fi
    fi
    exit 0 ;;
esac

printf '%s %s %s %s %s %s %s %s %s %s\n' "$st" "$since" "${walked:-0}" "${ev:--}" "${evt:-0}" "${wake:-0}" "${prev:-idle}" "$ts" "$wf" "$sf" > "$f"
exit 0
