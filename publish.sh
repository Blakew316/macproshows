#!/bin/sh
# Hands the build in build/ to the Mac Pro: the Mac Studio's converter serves it, and the app on the Mac Pro takes it
# by itself (Sources/Updater.swift). Run after ./build.sh on the Mac Studio.
set -e
cd "$(dirname "$0")"
R=~/"Library/Application Support/macproshows-release"
mkdir -p "$R"
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" build/Shows.app/Contents/Info.plist)
rm -rf "build/Woodruff Watch.app" && cp -R build/Shows.app "build/Woodruff Watch.app"
ditto -c -k --keepParent "build/Woodruff Watch.app" "$R/app.zip.new" && mv "$R/app.zip.new" "$R/app.zip"
printf '{"build": %s}\n' "$BUILD" > "$R/version.json"
echo "published build $BUILD"
