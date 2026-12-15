#!/bin/sh
# Per-thread CPU of the running game over N seconds (default 30), while fightbot.py fights.
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
P=com.dungeonrampage.haxe; N=${1:-30}
PID=$(adb shell pidof $P | tr -d '\r')
snap() { adb shell "for t in /proc/$PID/task/*; do echo \$(basename \$t) \$(cat \$t/comm | tr ' ' _) \$(cut -d' ' -f14,15 \$t/stat); done"; }
snap > /tmp/t0.txt
python fightbot.py $N
snap > /tmp/t1.txt
awk -v n=$N 'NR==FNR{a[$1]=$3+$4;next}{d=($3+$4)-a[$1]; if(d>n/2) printf "%4d%%  %s\n", d/n, $2}' /tmp/t0.txt /tmp/t1.txt | sort -rn | head -15
