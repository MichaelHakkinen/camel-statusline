#!/usr/bin/env bash
# Side-by-side CPU measurement with nanosecond precision (/proc/<pid>/schedstat).
# Usage: measure.sh <state> <secs_since> <HH:MM> <seconds>   (Linux only)
D="$HOME/.claude/camel"; rm -f "$D"/sub-* 2>/dev/null
N=$(date +%s)
echo "$1 $(( N - $2 )) 20 - 0 0 idle 1" > "$D/state-pf"
ns() { awk '{print $1}' "/proc/$1/schedstat"; }
CAMEL_TIME=$3 perl "$D/camel-player.pl" > /dev/null 2>&1 &
P=$!
perl -e 'select(undef,undef,undef,1/30) while 1' &
F1=$!
perl -e '$s=q(x)x4000; while(1){select(undef,undef,undef,1/30); syswrite STDOUT,$s}' > /dev/null &
F2=$!
sleep 20
R=$(pgrep -P "$P" bash)
p0=$(ns "$P"); r0=$(ns "$R"); f10=$(ns "$F1"); f20=$(ns "$F2")
sleep "$4"
p1=$(ns "$P"); r1=$(ns "$R"); f11=$(ns "$F1"); f21=$(ns "$F2")
pct() { awk -v a="$1" -v b="$2" -v s="$4" 'BEGIN{printf "%.3f", (b-a)/(s*1e9)*100}'; }
echo "camel player ($1, $3) ... $(pct "$p0" "$p1" x "$4")%"
echo "renderer (asleep) ......... $(pct "$r0" "$r1" x "$4")%"
echo "floor: perl 30 wakeups/s .. $(pct "$f10" "$f11" x "$4")%"
echo "floor: + 11 KB per frame .. $(pct "$f20" "$f21" x "$4")%"
kill "$P" "$F1" "$F2"
wait 2>/dev/null
