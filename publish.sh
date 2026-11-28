#!/bin/sh
# Hands the build in build/ to the Mac Pro: the Mac Studio's converter serves it, iCloud Drive holds it, and the app on the Mac Pro takes it
# by itself (Sources/Updater.swift). Run after ./build.sh on the Mac Studio.
set -e
cd "$(dirname "$0")"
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
