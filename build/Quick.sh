#!/bin/sh
# Fast test loop for the emulator (needs a DEV=1 build installed once, and adb root):
#   sh Quick.sh          -> compiles the game library only, swaps it into the installed app, restarts the game
# No Gradle, no APK, no reinstall. Uploads still need a full build-apk.sh build.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/env.sh"
[ "$1" = "--no-compile" ] || QUICK=1 sh "$HERE/build-apk.sh"
export MSYS_NO_PATHCONV=1
P=com.dungeonrampage.haxe
SO="${DRH_GAME:-$HERE/../../DRH-Android}/bin/android/bin/app/src/main/jniLibs/arm64-v8a/libApplicationMain.so"
STRIP="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-strip.exe"
"$STRIP" --strip-unneeded -o "$(cygpath -m "$HERE/libApplicationMain.quick.so")" "$(cygpath -m "$SO")"
DIR=$(adb shell pm path $P | head -1 | sed 's/package://; s/base.apk//' | tr -d '\r')
adb shell "ls ${DIR}lib/arm64/libApplicationMain.so" >/dev/null 2>&1 || { echo "Installed APK keeps its library packed: install a DEV=1 build first"; exit 1; }
adb shell am force-stop $P
adb push "$(cygpath -m "$HERE/libApplicationMain.quick.so")" /data/local/tmp/libApplicationMain.so | tail -1
adb shell "cp /data/local/tmp/libApplicationMain.so ${DIR}lib/arm64/libApplicationMain.so && chown system:system ${DIR}lib/arm64/libApplicationMain.so && chmod 755 ${DIR}lib/arm64/libApplicationMain.so && restorecon ${DIR}lib/arm64/libApplicationMain.so && rm /data/local/tmp/libApplicationMain.so"
echo "Swapped in: $(head -1 "$HERE/build-number.txt" | sed 's/^/Build /')"
