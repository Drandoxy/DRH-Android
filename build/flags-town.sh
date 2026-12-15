#!/bin/sh
# Town FPS for several dev.json settings on the installed build: sh flags-town.sh '{"batch":false}' '{"batch":true}' ...
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
P=com.dungeonrampage.haxe
for f in "$@"; do
	adb shell "run-as $P sh -c 'echo '\''$f'\'' > files/dev.json'"
	echo "== $f"
	sh ab-town.sh - api 2>&1 | tail -2 | sed 's/.*main loop/main loop/; s/, gc .*//; s/, starling [0-9]*% of time//; s/, [0-9]* small hitches 20-50 ms//; s/, [0-9]* MB heap//' | cut -c1-520
	echo "   sweep errors: $(adb logcat -d | grep -a -c 'SWEEP ERROR')"
done
