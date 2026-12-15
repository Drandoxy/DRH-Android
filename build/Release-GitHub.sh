#!/bin/sh
# Publishes a tested APK as a GitHub release of this repo (needs the GitHub CLI, logged in).
#   sh build/Release-GitHub.sh <apk> <build number> [notes file]
# The asset is always named DungeonRampageHaxe.apk, so releases/latest/download/DungeonRampageHaxe.apk
# stays the same link.
set -e
APK=$1; B=$2; NOTES=$3
[ -f "$APK" ] && [ -n "$B" ] || { echo "Usage: sh Release-GitHub.sh <apk> <build number> [notes file]"; exit 1; }
REPO=${DRH_RELEASE_REPO:-Drandoxy/DRH-Android}
TMP=$(mktemp -d)
cp "$APK" "$TMP/DungeonRampageHaxe.apk"
[ -n "$NOTES" ] || { NOTES="$TMP/notes.md"; echo "Build $B." > "$NOTES"; }
gh release create "build-$B" "$TMP/DungeonRampageHaxe.apk" --repo "$REPO" --title "Build $B" --notes-file "$NOTES" --latest
rm -rf "$TMP"
echo "https://github.com/$REPO/releases/tag/build-$B"
