#!/bin/sh
# Pictures of the app from the simulator, for checking the look before a build goes to the iPhones: each tab, then
# the keyboard panel (each page of its Mac keys, a modifier down for one key and one held, the keys put away).
#   ./remote-ios/shots.sh <folder>
# APP=<a built WoodruffRemote.app> takes them of a build that's there already (sim-build.sh's), not one made here.
# DEVICE=<a model, as "iPhone 13 mini"> takes them on that model, made if there's none: the narrowest screen is
# where a row first runs out of room. PANEL=1 takes only the keyboard panel's.
set -e
cd "$(dirname "$0")"
OUT=${1:-/tmp/remote-shots}
mkdir -p "$OUT"
if [ -z "$APP" ]; then
  xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/sim build -quiet
  APP=$(ls -d build/sim/Build/Products/Debug-iphonesimulator/WoodruffRemote.app)
fi
# An iPhone on iOS 26 or newer (the app's floor), the model asked for if one was; made once if there's none.
DEV=$(xcrun simctl list devices available -j | DEVICE="$DEVICE" /usr/bin/python3 -c '
import json, os, sys, re
want = os.environ.get("DEVICE", "")
d = json.load(sys.stdin)["devices"]
for rt in sorted(d, reverse=True):
    m = re.search(r"iOS-(\d+)", rt)
    if m and int(m.group(1)) >= 26:
        for x in d[rt]:
            if x["name"] == want if want else x["name"].startswith("iPhone"):
                print(x["udid"]); sys.exit()
')
if [ -z "$DEV" ]; then
  RT=$(xcrun simctl list runtimes -j | /usr/bin/python3 -c '
import json, sys
r = [x for x in json.load(sys.stdin)["runtimes"] if x.get("platform") == "iOS" and x.get("isAvailable") and int(x["version"].split(".")[0]) >= 26]
print(r[-1]["identifier"] if r else "")')
  DEV=$(xcrun simctl create "${DEVICE:-Remote shots}" "${DEVICE:-iPhone 17 Pro}" "$RT")
fi
echo "Starting the simulator $DEV"
xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null
xcrun simctl install "$DEV" "$APP"

# A picture named $1, of the app opened with the rest (App.swift's -tab, Keyboard.swift's -keys, -armed and -held).
# (Each is named as it's taken, so a run that stops says where.)
shot() {
  name=$1
  shift
  echo "Picture: $name"
  xcrun simctl terminate "$DEV" com.blakew316.macproshows.remote 2>/dev/null || true
  xcrun simctl launch "$DEV" com.blakew316.macproshows.remote "$@" >/dev/null
  sleep 9
  xcrun simctl io "$DEV" screenshot "$OUT/$name.png" >/dev/null 2>&1
}
# (A new simulator shows how to type by sliding the first time its keyboard comes up, over the keyboard, and only
# that once: that time is spent here, on a picture that isn't kept.)
shot first-keyboard -tab trackpad -keys keys
rm -f "$OUT/first-keyboard.png"
if [ -z "$PANEL" ]; then
  for t in watch remote trackpad search; do shot "$t" -tab "$t"; done
fi
for p in keys shortcuts media function; do shot "panel-$p" -tab trackpad -keys "$p"; done
shot panel-held -tab trackpad -keys keys -armed command -held shift
shot panel-field -tab trackpad -keys field
echo done > "$OUT/done"
