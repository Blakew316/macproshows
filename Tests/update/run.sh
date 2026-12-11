#!/bin/sh
# The app settling into its place and taking a build, done for real on this Mac: Tests/update/run.sh
# What Sources/Home.swift and Sources/Updater.swift ask of macOS (open, rsync, what is running) can't be checked
# anywhere but on a Mac. A small app with those files compiled in as they are (main.swift here) is opened from a
# folder standing for iCloud Drive, with a folder standing for Applications that holds a build that can't open:
# it has to end up there, running. Then it is offered a newer build that opens, one that can't, and a newer one
# again: the first and third have to be taken, the second taken out again with the build before it put back.
# Nothing is shown, nothing outside its own folder is touched, and it takes about two minutes.
set -e
cd "$(dirname "$0")/../.."
ID=com.blakew316.macproshows.trial
T=$(mktemp -d /tmp/ww-update.XXXXXX)
PLACE="$T/Applications/Woodruff Watch.app"
STRAY="$T/iCloud Drive/Woodruff Watch 2.app"
SUPPORT="$T/support"
finish() {
  pkill -f "$T/" 2>/dev/null || true
  defaults delete "$ID" >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap finish EXIT
xcrun swiftc -swift-version 5 -O -o "$T/Shows" Sources/Home.swift Sources/Updater.swift Sources/Settle.swift Tests/update/main.swift 2>"$T/swiftc.txt" \
  || { cat "$T/swiftc.txt"; echo "FAILED: the trial app didn't build"; exit 1; }
defaults delete "$ID" >/dev/null 2>&1 || true
defaults write "$ID" appPlace "$PLACE"
defaults write "$ID" appSupport "$SUPPORT"
defaults write "$ID" updateZip "$T/offer.zip"
defaults write "$ID" updateWait -int 12
defaults write "$ID" trialLog "$T/log"

# An app of build $2 in $1: one that opens ("up"), or one whose program ends at once ("dead").
make() {
  rm -rf "$1" && mkdir -p "$1/Contents/MacOS"
  cat > "$1/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Woodruff Watch</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleExecutable</key><string>Shows</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$2</string>
</dict></plist>
PLIST
  if [ "$3" = up ]; then cp "$T/Shows" "$1/Contents/MacOS/Shows"
  else printf '#!/bin/sh\nexit 1\n' > "$1/Contents/MacOS/Shows"; chmod +x "$1/Contents/MacOS/Shows"; fi
}
offer() { make "$T/made/Woodruff Watch.app" "$1" "$2"; rm -f "$T/offer.zip"; ditto -c -k --keepParent "$T/made/Woodruff Watch.app" "$T/offer.zip"; }
build_at() { /usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$1/Contents/Info.plist" 2>/dev/null || echo none; }
mark() { cat "$SUPPORT/$1" 2>/dev/null || echo none; }
running() { pgrep -f "$1/Contents/MacOS/Shows" >/dev/null 2>&1; }
# Waits up to $1 seconds for the rest of the line to come true.
until_true() { n=$(($1 * 2)); shift; while [ $n -gt 0 ]; do if "$@"; then return 0; fi; sleep 0.5; n=$((n - 1)); done; return 1; }
FAILED=0
say() { if [ "$1" = "$2" ]; then echo "ok   $3: $1"; else echo "FAIL $3: got $1, wanted $2"; FAILED=1; fi; }
again() { pkill -f "$PLACE/Contents/MacOS/Shows" 2>/dev/null || true; sleep 1; open "$PLACE"; }

echo "1. Applications holds a build that can't open; a copy of build 100 is opened in iCloud Drive"
make "$PLACE" 80 dead
make "$STRAY" 100 up
open "$STRAY"
is_100() { [ "$(mark opened)" = 100 ] && running "$PLACE"; }
until_true 30 is_100 || true
say "$(build_at "$PLACE")" 100 "the build in Applications"
say "$(mark opened)" 100 "the build that said it came up"
say "$(running "$PLACE" && echo yes || echo no)" yes "the one in Applications is running"
say "$(running "$STRAY" && echo yes || echo no)" no "the copy in iCloud Drive is running"

echo "2. the copy in iCloud Drive is opened again"
open "$STRAY"
sleep 6
say "$(running "$STRAY" && echo yes || echo no)" no "the copy in iCloud Drive is running"
say "$(pgrep -f "$T/.*/Contents/MacOS/Shows" | wc -l | tr -d ' ')" 1 "copies running"
say "$(grep -c "is opened instead" "$T/log")" 2 "times a copy handed over to Applications"

echo "3. build 101 is on offer, and opens"
offer 101 up
again
is_101() { [ "$(mark opened)" = 101 ] && running "$PLACE"; }
until_true 40 is_101 || true
say "$(build_at "$PLACE")" 101 "the build in Applications"
say "$(mark opened)" 101 "the build that said it came up"
say "$(build_at "$SUPPORT/before")" 100 "the build kept beside it"
say "$(mark failed)" none "the build written as failed"

echo "4. build 102 is on offer, and can't open"
offer 102 dead
again
back() { [ "$(mark failed)" = 102 ] && [ "$(mark opened)" = 101 ] && running "$PLACE"; }
until_true 60 back || true
say "$(mark failed)" 102 "the build written as failed"
say "$(build_at "$PLACE")" 101 "the build in Applications"
say "$(running "$PLACE" && echo yes || echo no)" yes "the one in Applications is running"
say "$(grep -c "build 102 was put in and didn't open here" "$T/log")" 1 "times it said so"
again
sleep 8
say "$(build_at "$PLACE")" 101 "the build in Applications, with 102 still on offer"
say "$(grep -c "build 102 didn't open here before" "$T/log")" 1 "times it left 102 alone"

echo "5. build 103 is on offer, and opens"
offer 103 up
again
is_103() { [ "$(mark opened)" = 103 ] && running "$PLACE"; }
until_true 40 is_103 || true
say "$(build_at "$PLACE")" 103 "the build in Applications"
say "$(build_at "$SUPPORT/before")" 101 "the build kept beside it"

if [ "$FAILED" = 0 ]; then echo "passed"; else echo "--- what the app noted:"; cat "$T/log" 2>/dev/null; echo "FAILED"; exit 1; fi
