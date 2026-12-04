#!/bin/sh
# Pictures of the app from the simulator, for checking the look before a build goes to the iPhones: each tab, the
# Mac page as Settings can have it (with its strip, with the edge's keys flicked away, bare, with a modifier down
# and one held, with its Wake Display button), the Commands page further down and searched, then the keyboard panel.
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

# A picture named $1, of the app opened with the rest (App.swift's -tab and -wake, Prefs.swift's -show,
# CommandsView.swift's -at and -find, Keyboard.swift's -keys, -armed and -held).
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
shot first-keyboard -tab mac -keys up
rm -f "$OUT/first-keyboard.png"
if [ -z "$PANEL" ]; then
  for t in mac watch commands settings search; do shot "$t" -tab "$t"; done
  shot mac-strip -tab mac -show strip
  shot mac-closed -tab mac -show closed
  shot mac-bare -tab mac -show bare
  shot mac-held -tab mac -armed command -held shift
  # (The Wake Display button in words, and as its sun alone once a modifier's chip shares the row.)
  shot mac-wake -tab mac -wake show
  shot mac-wake-held -tab mac -wake show -armed command
  shot commands-edit -tab commands -at Edit
  shot commands-keys -tab commands -at Keys
  shot commands-find -tab commands -find vol
fi
shot panel -tab mac -keys up
shot panel-held -tab mac -keys up -armed command -held shift
echo done > "$OUT/done"
