#!/bin/sh
# Town FPS: sh ab-town.sh [apk/X.apk|-] mod1 mod2 ...   ("-" = keep the installed build)
# Starts the game, waits until it is in town, closes the daily popup, prints two 20 s "boost: perf" lines.
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
P=com.dungeonrampage.haxe
APK=$1; shift
[ "$APK" != "-" ] && adb install -r -d "$(cygpath -m "$APK")" | tail -1
J=$(python -c "import json,sys;print(json.dumps({'mods':[{'id':i} for i in sys.argv[1:]]}))" "$@")
adb shell "run-as $P sh -c 'echo '\''$J'\'' > files/mods/enabled.json'"
adb shell am force-stop $P; adb logcat -c
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
for i in $(seq 1 60); do adb shell dumpsys activity activities | grep -q "ResumedActivity.*LauncherActivity" && break; sleep 1; done
sleep 2; adb shell input keyevent KEYCODE_BACK
# In town once a perf line says so (the first one may still be loading).
for i in $(seq 1 90); do adb logcat -d | grep -a "boost: perf" | grep -q ", town" && break; sleep 2; done
adb shell input swipe 1548 117 1549 118 250
N=$(adb logcat -d | grep -a -c "boost: perf")
for i in $(seq 1 40); do [ $(adb logcat -d | grep -a -c "boost: perf") -ge $((N + 3)) ] && break; sleep 2; done
adb logcat -d | grep -a "boost: perf" | sed 's/.*boost: //' | tail -2
