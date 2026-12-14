#!/usr/bin/env bash
# Like measure.sh, but the output goes through a real pseudo-terminal (what a
# terminal window does), so the kernel's terminal processing is included.
D="$HOME/.claude/camel"
N=$(date +%s)
echo "working $(( N - 25 )) 20 - 0 0 idle 1" > "$D/state-pf"
ns() { awk '{print $1}' "/proc/$1/schedstat"; }
script -qc "stty cols 121 rows 20; CAMEL_TIME=10:00 exec perl $D/camel-player.pl" /dev/null > /dev/null 2>&1 &
S1=$!
script -qc "exec perl -e '\$s=q(x)x11000; while(1){select(undef,undef,undef,0.1); syswrite STDOUT,\$s}'" /dev/null > /dev/null 2>&1 &
S2=$!
sleep 20
P=$(pgrep -f "^perl $D/camel-player.pl" | head -1)
F=$(pgrep -f "^perl -e .*x11000" | head -1)
p0=$(ns "$P"); f0=$(ns "$F")
sleep "$1"
p1=$(ns "$P"); f1=$(ns "$F")
pct() { awk -v a="$1" -v b="$2" -v s="$3" 'BEGIN{printf "%.3f", (b-a)/(s*1e9)*100}'; }
echo "walking, real terminal: player $(pct "$p0" "$p1" "$1")% | floor (perl writing 11 KB 10x/s to a terminal) $(pct "$f0" "$f1" "$1")%"
kill "$S1" "$S2" "$P" "$F" 2>/dev/null
wait 2>/dev/null
