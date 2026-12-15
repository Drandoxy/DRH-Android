#!/bin/sh
# Mods on the phone build: on the emulator, opens the mods screen, installs mods from the index
# (Browse, search, Install), taps Play, then reads last-run.json: every mod must be "ok".
# Usage: sh Test-Mods.sh "Popup Hider" "Cooldown Text"   (names as the mods list shows them)
export MSYS_NO_PATHCONV=1
PKG=com.dungeonrampage.haxe
TMP=$(cygpath -m "$(mktemp -d)")
ui() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb shell cat /sdcard/ui.xml > "$TMP/ui.xml"; }
# Centre of the first node whose text matches $1 (regex), after $2 matches (optional anchor).
tap() {
	ui
	XY=$(python -X utf8 - "$TMP/ui.xml" "$1" "$2" <<'PY'
import re,sys
x=open(sys.argv[1],encoding='utf-8').read()
want=re.compile(sys.argv[2]); anchor=sys.argv[3] if len(sys.argv)>3 else ''
seen=not anchor
for m in re.finditer(r'<node [^>]*?text="([^"]*)"[^>]*?class="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x):
    t=m.group(1)
    if sys.argv[2]=='EDIT': t='EDIT' if m.group(2).endswith('EditText') else t
    if not seen and anchor and re.search(anchor,t): seen=True; continue
    if seen and want.fullmatch(t):
        a,b,c,d=map(int,m.groups()[2:]); print((a+c)//2,(b+d)//2); break
PY
)
	[ -n "$XY" ] || { echo "not on screen: $1"; return 1; }
	adb shell input tap $XY
}
adb logcat -c
adb shell am force-stop $PKG
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
for i in $(seq 1 60); do
	adb shell dumpsys activity activities | grep -q "ResumedActivity.*LauncherActivity" && break
	sleep 1
done
sleep 2
tap "Catalog" || exit 1
sleep 6
for name in "$@"; do
	tap EDIT || exit 1
	adb shell input text "$(echo "$name" | sed 's/ /%s/g')"
	sleep 1
	adb shell input keyevent KEYCODE_ESCAPE
	tap "Install|Installed|Update" "^$name$" || exit 1
	sleep 12
	ui; grep -o 'text="[^"]*installed[^"]*"' "$TMP/ui.xml" | head -2
	tap EDIT; adb shell input keyevent KEYCODE_MOVE_END; for k in $(seq 1 40); do adb shell input keyevent KEYCODE_DEL; done
done
tap "Installed \([0-9]+\)" || exit 1
sleep 1
ui; grep -o 'text="[^"]*"' "$TMP/ui.xml" | head -40
tap "PLAY" || adb shell input keyevent KEYCODE_BACK
echo "Play; waiting 90 s for the game to load the mods..."
sleep 90
adb shell run-as $PKG cat files/mods/enabled.json
adb shell run-as $PKG cat files/mods/last-run.json || { echo "FAIL: no last-run.json"; exit 1; }
adb logcat -d | grep -a -i -E "modding|cppia|hxscript" | head -40
adb shell pidof $PKG >/dev/null || { echo "FAIL: the game is not running"; exit 1; }
adb shell run-as $PKG cat files/mods/last-run.json | grep -q '"status": "failed"\|"status": "skipped"' && { echo "FAIL: a mod failed"; exit 1; }
echo "OK: mods loaded"
