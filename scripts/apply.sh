#!/bin/sh
# Applies the Android port to a Dungeon Rampage Haxe checkout (cloned with --recursive).
#   sh scripts/apply.sh <DRH checkout>            checks out the DRH and submodule commits in UPSTREAM.txt, then applies
#   sh scripts/apply.sh <DRH checkout> --no-pin   applies to whatever is checked out (a newer DRH), with 3-way merges
# The checkout is switched to LF line endings (core.autocrlf false), as the patches are.
set -e
PORT=$(cd "$(dirname "$0")/.." && pwd)
[ -d "$1/.git" ] || { echo "Usage: sh scripts/apply.sh <Dungeon-Rampage-Haxe checkout> [--no-pin]"; exit 1; }
GAME=$(cd "$1" && pwd)
PIN=1
[ "$2" = "--no-pin" ] && PIN=0

prepare() { # dir [commit]
	git -C "$1" config core.autocrlf false
	if [ -n "$2" ]; then
		git -C "$1" fetch -q origin 2>/dev/null || true
		git -C "$1" checkout -q --force "$2"
	fi
	# Rewrite the working files with LF endings.
	git -C "$1" rm -q -r --cached . >/dev/null
	git -C "$1" reset -q --hard
}

apply_patch() { # dir patch
	[ -f "$2" ] || return 0
	if git -C "$1" apply --3way --whitespace=nowarn "$2"; then
		echo "Applied $(basename "$2")"
	else
		echo "Conflicts in $(basename "$2"): resolve them in $1"
		FAILED=1
	fi
}

FAILED=0
if [ $PIN = 1 ]; then
	prepare "$GAME" "$(awk 'NR == 1 { print $2 }' "$PORT/UPSTREAM.txt")"
	git -C "$GAME" submodule update --init --recursive -q
else
	prepare "$GAME"
fi
apply_patch "$GAME" "$PORT/patches/game.patch"

awk 'NR > 1 { print $1, $2 }' "$PORT/UPSTREAM.txt" | while read -r path commit; do
	if [ $PIN = 1 ]; then prepare "$GAME/$path" "$commit"; else prepare "$GAME/$path"; fi
done
for p in "$PORT"/patches/*.patch; do
	name=$(basename "$p" .patch)
	[ "$name" = game ] && continue
	apply_patch "$GAME/submodules/$name" "$p"
done

cp -r "$PORT/overlay/." "$GAME/"
# Files that need the checkout's own folder have @DRH_GAME@ in its place
WIN=$(cygpath -m "$GAME" 2>/dev/null || echo "$GAME")
grep -rlF "@DRH_GAME@" "$GAME/src-android" "$GAME/project-android.xml" | while read -r f; do sed -i "s|@DRH_GAME@|$WIN|g" "$f"; done
echo "Added $(find "$PORT/overlay" -type f | wc -l) files"
[ $FAILED = 0 ] && echo "Done: build with build/build-apk.sh" || { echo "Done with conflicts"; exit 1; }
