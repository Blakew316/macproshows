#!/bin/sh
# Pictures of each tab, from the simulator (for checking the look on the Mac Studio): ./remote-ios/shots.sh <folder>
set -e
cd "$(dirname "$0")"
OUT=${1:-/tmp/remote-shots}
mkdir -p "$OUT"
xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/sim build -quiet
# An iPhone on iOS 26 or newer (the app's floor); made once if there's none.
DEV=$(xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys, re
d = json.load(sys.stdin)["devices"]
for rt in sorted(d, reverse=True):
    m = re.search(r"iOS-(\d+)", rt)
    if m and int(m.group(1)) >= 26:
        for x in d[rt]:
            if x["name"].startswith("iPhone"):
                print(x["udid"]); sys.exit()
')
if [ -z "$DEV" ]; then
  RT=$(xcrun simctl list runtimes -j | /usr/bin/python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x.get("platform") == "iOS" and x.get("isAvailable") and int(x["version"].split(".")[0]) >= 26]
print(r[-1]["identifier"] if r else "")')
  DEV=$(xcrun simctl create "Remote shots" "iPhone 17 Pro" "$RT")
fi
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
