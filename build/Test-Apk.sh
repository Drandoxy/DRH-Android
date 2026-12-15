#!/bin/sh
# Checks an APK before it is uploaded for the phone: signature, then install + start on the
# emulator (Start-Emulator.ps1), and that the game is still running 40 s later without a crash.
# Usage: sh Test-Apk.sh [apk]   (default: newest apk/DungeonRampageHaxe-buildN.apk)
# Exit 0 = OK to upload.
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && pwd)"
APK="$1"
[ -f "$APK" ] || [ -z "$APK" ] || { echo "FAIL: $APK not found"; exit 1; }
[ -z "$APK" ] && APK=$(ls "$HERE"/apk/DungeonRampageHaxe-build*.apk | sort -t d -k3 -V | tail -1)
# Windows tools (apksigner, aapt, adb) need a Windows path; path conversion is off above.
APK=$(cygpath -m "$APK")
PKG=com.dungeonrampage.haxe
BT=$(ls -d /c/Android/Sdk/build-tools/* | tail -1)
echo "Testing $APK"

"$BT/apksigner.bat" verify "$APK" >/dev/null 2>&1 || { echo "FAIL: signature does not verify"; exit 1; }
"$BT/aapt.exe" dump badging "$APK" | grep -q "native-code: 'arm64-v8a'" || { echo "FAIL: no arm64 code"; exit 1; }

adb get-state >/dev/null 2>&1 || { echo "FAIL: emulator not running (run Start-Emulator.ps1)"; exit 1; }
adb install -r "$APK" 2>&1 | tail -1 | grep -q Success || { echo "FAIL: install refused"; exit 1; }
adb logcat -c
adb shell am force-stop $PKG
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
# Steam signs in with the saved token, then the mods screen waits for Play (Back = Play).
for i in $(seq 1 60); do
	adb shell dumpsys activity activities | grep -q "ResumedActivity.*LauncherActivity" && break
	sleep 1
done
adb shell dumpsys activity activities | grep -q "ResumedActivity.*LauncherActivity" || { echo "FAIL: the mods screen did not open"; exit 1; }
sleep 2
adb shell input keyevent KEYCODE_BACK
sleep 40
# Only the game's own crashes count (system helpers it starts, e.g. lshal, may crash harmlessly).
CRASH="Process: $PKG|pid [0-9]+ \\($PKG\\)|>>> $PKG <<<"
if adb logcat -d | grep -a -q -E "$CRASH"; then
	adb logcat -d | grep -a -E -B2 -A6 "$CRASH" | head -24
	echo "FAIL: crash at start"; exit 1
fi
adb shell pidof $PKG >/dev/null || { echo "FAIL: the game is not running"; exit 1; }
adb logcat -d | grep -a -q "STEAMWORKS API is available" || { echo "FAIL: the game did not start past the mods screen"; exit 1; }
echo "OK: installs and runs"
