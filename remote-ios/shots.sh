#!/bin/sh
# Pictures of each tab, from the simulator (for checking the look on the Mac Studio): ./remote-ios/shots.sh <folder>
set -e
cd "$(dirname "$0")"
OUT=${1:-/tmp/remote-shots}
mkdir -p "$OUT"
xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/sim build -quiet
DEV=$(xcrun simctl list devices available | grep -E "iPhone 1[6-9] Pro \(|iPhone Air \(|iPhone 1[6-9] \(" | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null
APP=$(ls -d build/sim/Build/Products/Debug-iphonesimulator/WoodruffRemote.app)
xcrun simctl install "$DEV" "$APP"
for t in watch remote trackpad search; do
  xcrun simctl terminate "$DEV" com.blakew316.macproshows.remote 2>/dev/null || true
  xcrun simctl launch "$DEV" com.blakew316.macproshows.remote -tab $t >/dev/null
  sleep 9
  xcrun simctl io "$DEV" screenshot "$OUT/$t.png" >/dev/null 2>&1
done
echo done > "$OUT/done"
