#!/bin/sh
# Builds Woodruff Remote for the simulator, unsigned and without the Mac Studio's keys: remote-ios/sim-build.sh
# It's how the checks on GitHub see that the app still builds, and what their pictures are taken of (shots.sh).
# The app is left in remote-ios/build/dd/Build/Products/Debug-iphonesimulator. The build that goes to the iPhones
# is build.sh, on the Mac Studio.
set -e
cd "$(dirname "$0")"
command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
# (The Mac Studio's build writes the meeting point's address and key here; this build has neither.)
[ -f Remote.plist ] || plutil -create xml1 Remote.plist
xcrun swift make-icon.swift ../Resources/AppIcon.iconset/icon_512x512@2x.png Assets.xcassets/AppIcon.appiconset/icon.png
xcodegen generate --quiet
xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build -quiet
