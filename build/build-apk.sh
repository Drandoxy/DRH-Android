#!/bin/sh
# Builds the Dungeon Rampage Android APK (debug-signed) with light settings:
# hxcpp on 2 threads, Gradle with 1 worker and 1 GB heap. Logs go next to this script.
# EMU=1 builds for the x86_64 emulator instead of arm64 phones.
# DEV=1: the APK keeps its game library as a separate file on the device, so Quick.sh can swap it.
# QUICK=1: compile the game library only (no SWF/font regeneration, no Gradle); used by Quick.sh.
# Output: DRH-Android/bin/android/bin/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
# Gradle (gradlew -> Windows java) needs MSYS path conversion; a caller may have turned it off.
unset MSYS_NO_PATHCONV
. "$HERE/env.sh"
GAME="${DRH_GAME:-$HERE/../../DRH-Android}"
cd "$GAME"
if [ "$QUICK" != "1" ]; then
	haxe edits/swf_libraries/generate.hxml > "$HERE/swf-libraries.log" 2>&1
	haxe edits/ffdec_fonts/export_swf_fonts.hxml > "$HERE/fonts.log" 2>&1 || true
fi
# Build number, shown in-game under the FPS (android.BuildInfo)
BUILD=$(( $(cat "$HERE/build-number.txt" 2>/dev/null || echo 0) + 1 ))
echo $BUILD > "$HERE/build-number.txt"
STAMP=$(date +"%d %b %H:%M")
cat > src-android/android/BuildInfo.hx <<HX
package android;

/** Written by build-apk.sh on every build. **/
class BuildInfo {
	public static inline final NUMBER = $BUILD;
	public static inline final TIME = "$STAMP";
	public static inline final LABEL = "Build $BUILD ($STAMP)";
}
HX
echo "Build $BUILD ($STAMP)"
echo "Compiling the game (hxcpp)..."
# Lime's own Gradle call fails on Windows; Gradle runs below instead.
ARCH_FLAG=""
[ "$EMU" = "1" ] && ARCH_FLAG="-Demulator"
[ "$UNIVERSAL" = "1" ] && ARCH_FLAG="-Duniversal"
touch "$HERE/.compile-start"
# EXTRA: more flags for test builds, e.g. EXTRA="-Dinput_debug".
haxelib run openfl build project-android.xml android -release -nocolor $ARCH_FLAG $EXTRA > "$HERE/game-android.log" 2>&1 || true
# hxcpp can fail without an "error:" line (a compiler crash): the game library must be new.
if [ -z "$(find bin/android/bin/app/src/main/jniLibs -name libApplicationMain.so -newer "$HERE/.compile-start" 2>/dev/null)" ]; then
	sed 's/\x1b\[[0-9;]*m//g' "$HERE/game-android.log" | grep -A3 "Error while running command\|Segmentation\|error:" | cut -c1-300 | head -12
	echo "Game compile failed (libApplicationMain.so not rebuilt), see game-android.log"; exit 1
fi
if grep -E "\.hx:[0-9]+: (characters|lines)|Error: |error:" "$HERE/game-android.log" | grep -q -v -i "warning"; then
	grep -E "\.hx:[0-9]+: |Error: |error:" "$HERE/game-android.log" | head -20
	echo "Game compile failed, see game-android.log"; exit 1
fi
# Keep only the native library of the target being built
if [ "$UNIVERSAL" = "1" ]; then :
elif [ "$EMU" = "1" ]; then rm -rf bin/android/bin/app/src/main/jniLibs/arm64-v8a bin/android/bin/app/src/main/jniLibs/armeabi-v7a
else rm -rf bin/android/bin/app/src/main/jniLibs/x86_64 bin/android/bin/app/src/main/jniLibs/armeabi-v7a; fi
[ "$QUICK" = "1" ] && { echo "Game library ready"; exit 0; }
echo "Packaging the APK (Gradle)..."
cd bin/android/bin
DEVFLAG=""
[ "$DEV" = "1" ] && DEVFLAG="-PdrhDev"
sh ./gradlew assembleDebug $DEVFLAG --no-daemon --max-workers=1 --console=plain -Dorg.gradle.jvmargs=-Xmx1g > "$HERE/gradle.log" 2>&1 || { grep -E "error|FAILED" "$HERE/gradle.log" | head -20; echo "Gradle failed, see gradle.log"; exit 1; }
ls -la "$PWD/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk"
if [ "$UNIVERSAL" = "1" ]; then
	mkdir -p "$HERE/apk"
	cp "$PWD/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk" "$HERE/apk/DungeonRampageHaxe-universal-build$BUILD.apk"
	echo "Universal APK: $HERE/apk/DungeonRampageHaxe-universal-build$BUILD.apk"
fi
