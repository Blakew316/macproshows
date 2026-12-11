#!/bin/sh
# Hands the build in build/ to the Mac Pro: the Mac Studio's converter serves it, iCloud Drive holds it, and the app on the Mac Pro takes it
# by itself (Sources/Updater.swift). Run after ./build.sh on the Mac Studio.
set -e
cd "$(dirname "$0")"
# Only a build whose asks of macOS were compared with what the Mac Pro's macOS is known to have (build.sh,
# asked.txt): one that asks for more can die there before it starts.
[ -f build/compared ] || { echo "not published: this build's asks of macOS weren't compared with asked.txt (build.sh says why)"; exit 1; }
# The converter running here takes a newer relay.py by itself. One started before it could is started again by this,
# in the background, once it isn't converting a film (relay/renew.py); nothing happens when it's up to date. Before
# the build is handed over, so the Mac Pro isn't fetching it from the converter at that moment.
/usr/bin/python3 relay/renew.py </dev/null >/dev/null 2>&1 || true
R=~/"Library/Application Support/macproshows-release"
mkdir -p "$R"
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" build/Shows.app/Contents/Info.plist)
rm -rf "build/Woodruff Watch.app" && cp -R build/Shows.app "build/Woodruff Watch.app"
ditto -c -k --keepParent "build/Woodruff Watch.app" "$R/app.zip.new" && mv "$R/app.zip.new" "$R/app.zip"
printf '{"build": %s}\n' "$BUILD" > "$R/version.json"
# The same build in iCloud Drive, where the Mac Pro looks when it can't reach the Mac Studio (copied whole, then renamed).
C=~/"Library/Mobile Documents/com~apple~CloudDocs"
if [ -d "$C" ]; then
  cp "$R/app.zip" "$C/.Woodruff Watch for Mac Pro.zip.new" && mv -f "$C/.Woodruff Watch for Mac Pro.zip.new" "$C/Woodruff Watch for Mac Pro.zip"
fi
echo "published build $BUILD"
