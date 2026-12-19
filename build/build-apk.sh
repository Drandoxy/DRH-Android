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
# Build number (a counter for every build, for the logs) and the version players see: the DRH
# version the port is on, then a 3-digit count of the port's releases on it (21.000, 21.001, ...).
# version-next.txt holds the version of the next build; every APK built counts it up (unique numbers).
BUILD=$(( $(cat "$HERE/build-number.txt" 2>/dev/null || echo 0) + 1 ))
echo $BUILD > "$HERE/build-number.txt"
STAMP=$(date +"%d %b %H:%M")
DRH=$(git describe --tags --abbrev=0 --match 'V[0-9]*' 2>/dev/null | sed 's/^V//; s/-.*//')
[ -n "$DRH" ] || { echo "No DRH version tag (V21...) found in the game checkout"; exit 1; }
VERSION=$(cat "$HERE/version-next.txt" 2>/dev/null || echo "$DRH.000")
# A new DRH version starts again at .000
[ "${VERSION%%.*}" = "$DRH" ] || VERSION="$DRH.000"
echo "$VERSION" > "$HERE/version-next.txt"
# Android's version code: 21.004 -> 21004 (always grows)
CODE=$(echo "$VERSION" | awk -F. '{printf "%d%03d", $1, $2}')
echo "$VERSION" > "$HERE/version-built.txt"
# The game's own release number (loading screen, mods' game version) is the DRH version too
sed -i "s/<haxedef name=\"drh_tag\" value=\"[0-9]*\" \/>/<haxedef name=\"drh_tag\" value=\"$DRH\" \/>/" project-android.xml
cat > src-android/android/BuildInfo.hx <<HX
package android;

/** Written by build-apk.sh on every build. **/
class BuildInfo {
	public static inline final NUMBER = $BUILD;
	public static inline final TIME = "$STAMP";
	public static inline final VERSION = "$VERSION";
	public static inline final LABEL = "v$VERSION ($STAMP)";
}
HX
echo "v$VERSION, build $BUILD ($STAMP)"
# ASTC copies of the DXT5 .atf textures (phone GPUs cannot read DXT); only new or changed files are converted
echo "Textures (ASTC)..."
python -I "$HERE/atf-astc.py" Resources bin/obj/atf-astc 3 > "$HERE/atf-astc.log" 2>&1 || { tail -5 "$HERE/atf-astc.log"; echo "Texture conversion failed, see atf-astc.log"; exit 1; }
echo "Compiling the game (hxcpp)..."
# Lime's own Gradle call fails on Windows; Gradle runs below instead.
ARCH_FLAG=""
[ "$EMU" = "1" ] && ARCH_FLAG="-Demulator"
[ "$UNIVERSAL" = "1" ] && ARCH_FLAG="-Duniversal"
touch "$HERE/.compile-start"
# EXTRA: more flags for test builds, e.g. EXTRA="-Dinput_debug".
haxelib run openfl build project-android.xml android -release -nocolor --meta-version=$VERSION --meta-buildNumber=$CODE $ARCH_FLAG $EXTRA > "$HERE/game-android.log" 2>&1 || true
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
# Full-screen 3840 x 2160 pictures stored at 2560 x 1440 (drawn at the same size, lighter to decode and upload)
python -I "$HERE/shrink-big-pictures.py" bin/android/bin/app/src/main/assets/lib || echo "shrink-big-pictures failed (pictures stay full size)"
[ "$QUICK" = "1" ] && { echo "Game library ready"; exit 0; }
echo "Packaging the APK (Gradle)..."
cd bin/android/bin
DEVFLAG=""
[ "$DEV" = "1" ] && DEVFLAG="-PdrhDev"
sh ./gradlew assembleDebug $DEVFLAG --no-daemon --max-workers=1 --console=plain -Dorg.gradle.jvmargs=-Xmx1g > "$HERE/gradle.log" 2>&1 || { grep -E "error|FAILED" "$HERE/gradle.log" | head -20; echo "Gradle failed, see gradle.log"; exit 1; }
ls -la "$PWD/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk"
# Phone builds: a tight copy named by version (Gradle's incremental packaging leaves empty space
# inside the APK), signed again with the same debug key
if [ "$EMU" != "1" ] && [ "$UNIVERSAL" != "1" ]; then
	mkdir -p "$HERE/apk"
	BT=$(ls -d /c/Android/Sdk/build-tools/* | tail -1)
	OUT="$HERE/apk/DungeonRampageHaxe-v$VERSION.apk"
	"$BT/zipalign.exe" -f -p 4 "$PWD/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk" "$OUT"
	"$BT/apksigner.bat" sign --ks "$USERPROFILE/.android/debug.keystore" --ks-pass pass:android --key-pass pass:android --ks-key-alias androiddebugkey "$OUT"
	echo "APK: $OUT"
	# Every APK gets its own number: the next build counts up, so a dev build and a release never share one
	# (a release is the tested build itself, or a new build with the next number)
	echo "$VERSION" | awk -F. '{printf "%d.%03d\n", $1, $2 + 1}' > "$HERE/version-next.txt"
fi
if [ "$UNIVERSAL" = "1" ]; then
	mkdir -p "$HERE/apk"
	cp "$PWD/app/build/outputs/apk/debug/DungeonRampageHaxe-debug.apk" "$HERE/apk/DungeonRampageHaxe-universal-build$BUILD.apk"
	echo "Universal APK: $HERE/apk/DungeonRampageHaxe-universal-build$BUILD.apk"
fi
