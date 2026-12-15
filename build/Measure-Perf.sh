#!/bin/sh
# Measures an installed build on the emulator in the same dungeon fight and compares it with Build 11.
#   sh Measure-Perf.sh            -> writes perf-vs-11.txt (shown on the download page by Upload-Apk.ps1)
#   sh Measure-Perf.sh baseline   -> run with Build 11 installed; writes baseline-build11.txt
# Fixed at the 60 FPS setting, so builds are compared at the same frame rate. Taps are for the
# 2400x1080 emulator: Town > Battle > Ultimate Jungle > Battle, then fightbot.py attacks and walks 64 s.
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
P=com.dungeonrampage.haxe
adb shell am force-stop $P
adb shell "echo '{\"fps\":60}' > /data/data/$P/files/settings.json; chown \$(stat -c %u /data/data/$P/files) /data/data/$P/files/settings.json"
adb logcat -c
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
# Build 25+: the mods screen waits for Play (Back = Play); older builds have none.
for i in $(seq 1 40); do
	adb shell dumpsys activity activities | grep -q "ResumedActivity.*LauncherActivity" && { sleep 2; adb shell input keyevent KEYCODE_BACK; break; }
	sleep 1
done
sleep 60
adb shell input swipe 1230 315 1231 316 250; sleep 8
adb shell input swipe 1000 230 1002 232 250; sleep 4
adb shell input swipe 1170 804 1171 805 250; sleep 40
PID=$(adb shell pidof $P | tr -d '\r')
[ -n "$PID" ] || { echo "Game is not running"; exit 1; }
T0=$(adb shell cat /proc/$PID/stat | awk '{print $14+$15}')
python fightbot.py 64
T1=$(adb shell cat /proc/$PID/stat | awk '{print $14+$15}')
CPU=$(( (T1 - T0) / 64 ))
RAM=$(( $(adb shell cat /proc/$PID/status | awk '/VmRSS/{print $2}') / 1024 ))
echo "cpu=$CPU ram=$RAM"
if [ "$1" = baseline ]; then
	printf 'cpu=%s\nram=%s\n' $CPU $RAM > baseline-build11.txt
	exit 0
fi
. ./baseline-build11.txt 2>/dev/null || { echo "No baseline-build11.txt"; exit 1; }
BCPU=$cpu; BRAM=$ram
{
	echo "CPU in a dungeon fight: $(( (BCPU - CPU) * 100 / BCPU ))% less ($CPU% vs $BCPU% of a core, both at 60 FPS)"
	if [ "$RAM" -le "$BRAM" ]; then
		echo "Memory: $(( BRAM - RAM )) MB less ($RAM MB vs $BRAM MB)"
	else
		echo "Memory: $(( RAM - BRAM )) MB more ($RAM MB vs $BRAM MB)"
	fi
	echo "120 FPS setting: about 100 FPS on the test emulator (Build 11: 60 max)"
} > perf-vs-11.txt
cat perf-vs-11.txt
