#!/bin/sh
# Publishes a tested APK as a GitHub release of this repo (needs the GitHub CLI, logged in).
#   sh build/Release-GitHub.sh <apk> <version, e.g. 21.000> [notes file] [stable|dev]
# The asset is always named DungeonRampageHaxe.apk. A stable release is the repo's latest release; a dev
# release is a pre-release. Then updates.json in the repo (read by the app's update checker) points the
# channel at this release: stable for everyone, dev for players who turned on dev builds.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
APK=$1; V=$2; NOTES=$3; CHANNEL=${4:-stable}
[ -f "$APK" ] && [ -n "$V" ] || { echo "Usage: sh Release-GitHub.sh <apk> <version> [notes file] [stable|dev]"; exit 1; }
case "$CHANNEL" in stable|dev) ;; *) echo "Channel must be stable or dev"; exit 1 ;; esac
REPO=${DRH_RELEASE_REPO:-Drandoxy/DRH-Android}
# The repo checkout holding updates.json: next to the build folder, or this script's parent in the repo
CHECKOUT=${DRH_REPO_DIR:-$HERE/../DRH-Android-repo}
[ -d "$CHECKOUT/.git" ] || CHECKOUT=$HERE/..
TMP=$(mktemp -d)
cp "$APK" "$TMP/DungeonRampageHaxe.apk"
[ -n "$NOTES" ] || { NOTES="$TMP/notes.md"; echo "v$V." > "$NOTES"; }
if [ "$CHANNEL" = stable ]; then
	gh release create "v$V" "$TMP/DungeonRampageHaxe.apk" --repo "$REPO" --title "v$V" --notes-file "$NOTES" --latest
else
	gh release create "v$V" "$TMP/DungeonRampageHaxe.apk" --repo "$REPO" --title "v$V (dev build)" --notes-file "$NOTES" --prerelease --latest=false
fi
rm -rf "$TMP"
URL="https://github.com/$REPO/releases/download/v$V/DungeonRampageHaxe.apk"
python - "$CHECKOUT/updates.json" "$CHANNEL" "$V" "$URL" <<'PY'
import json, os, sys
path, channel, version, url = sys.argv[1:5]
data = json.load(open(path)) if os.path.exists(path) else {}
data[channel] = {"version": version, "apk": url}
open(path, "w", newline="\n").write(json.dumps(data, indent=2) + "\n")
PY
git -C "$CHECKOUT" add updates.json
git -C "$CHECKOUT" commit -q -m "updates.json: $CHANNEL v$V" -- updates.json
git -C "$CHECKOUT" push -q
echo "https://github.com/$REPO/releases/tag/v$V ($CHANNEL)"
