# Build environment for build-apk.sh (Git Bash). Copy to env.sh and set the paths for your machine.
HERE_ENV=$(cd "$(dirname "${BASH_SOURCE:-$0}")" 2>/dev/null && pwd)
# Haxe 4.3.7 and Neko on the PATH
# export PATH="/c/HaxeToolkit/haxe:/c/HaxeToolkit/neko:$PATH"
# A haxelib repository of its own for the Android build (see docs/android-port.md, Building)
export HAXELIB_PATH="${HAXELIB_PATH:-$HERE_ENV/haxelib}"
export ANDROID_SDK=C:/Android/Sdk ANDROID_HOME=C:/Android/Sdk ANDROID_NDK_ROOT=C:/Android/Sdk/ndk/27.1.12297006
export JAVA_HOME="C:/Program Files/Microsoft/jdk-21.0.11.10-hotspot"
export ANDROID_SETUP=true
export LIME_CONFIG="$HERE_ENV/lime-config.xml"
# C++ compile threads: 2 is light; raise it if your PC stays cool (DRH_THREADS=6 sh build-apk.sh)
export HXCPP_COMPILE_THREADS=${DRH_THREADS:-2}
# Compiled objects are reused by content: switching a change off and on again does not recompile.
export HXCPP_COMPILE_CACHE="$HERE_ENV/hxcpp-cache"
