#!/bin/sh
# Fast test loop for the emulator (needs a DEV=1 build installed once, and adb root):
#   sh Quick.sh          -> compiles the game library only, swaps it into the installed app, restarts the game
#   EMU=1 sh Quick.sh    -> the same for an x86_64 emulator build (EMU=1 DEV=1 build-apk.sh installed once)
# No Gradle, no APK, no reinstall. Uploads still need a full build-apk.sh build.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/env.sh"
[ "$1" = "--no-compile" ] || QUICK=1 EMU=$EMU sh "$HERE/build-apk.sh"
if [ "$EMU" = "1" ]; then ABI=x86_64; LIB=x86_64; else ABI=arm64-v8a; LIB=arm64; fi
export MSYS_NO_PATHCONV=1
P=com.dungeonrampage.haxe
SO="${DRH_GAME:-$HERE/../../DRH-Android}/bin/android/bin/app/src/main/jniLibs/$ABI/libApplicationMain.so"
STRIP="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-strip.exe"
"$STRIP" --strip-unneeded -o "$(cygpath -m "$HERE/libApplicationMain.quick.so")" "$(cygpath -m "$SO")"
DIR=$(adb shell pm path $P | head -1 | sed 's/package://; s/base.apk//' | tr -d '\r')
adb shell "ls ${DIR}lib/$LIB/libApplicationMain.so" >/dev/null 2>&1 || { echo "Installed APK keeps its library packed: install a DEV=1 build first"; exit 1; }
adb shell am force-stop $P
adb push "$(cygpath -m "$HERE/libApplicationMain.quick.so")" /data/local/tmp/libApplicationMain.so | tail -1
adb shell "cp /data/local/tmp/libApplicationMain.so ${DIR}lib/$LIB/libApplicationMain.so && chown system:system ${DIR}lib/$LIB/libApplicationMain.so && chmod 755 ${DIR}lib/$LIB/libApplicationMain.so && restorecon ${DIR}lib/$LIB/libApplicationMain.so && rm /data/local/tmp/libApplicationMain.so"
echo "Swapped in: $(head -1 "$HERE/build-number.txt" | sed 's/^/Build /')"
