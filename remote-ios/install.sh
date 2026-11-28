#!/bin/sh
# Puts the newest Woodruff Remote on Blake's iPhone, when it isn't there yet. Run after each build and every ten
# minutes (a LaunchAgent, remote-ios/install-agent.sh), so an iPhone away from home gets it when it's back.
cd "$(dirname "$0")"
APP=build/WoodruffRemote.app
[ -d "$APP" ] || exit 0
BUILD=$(cat build/BUILD)
DONE=build/installed
LOG=~/Library/Logs/macproshows-remote-install.log
xcrun devicectl list devices 2>/dev/null | grep -i "iphone" | grep -i "blake" | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | while read -r UDID; do
  grep -qx "$UDID $BUILD" "$DONE" 2>/dev/null && continue
  if xcrun devicectl device install app --device "$UDID" "$APP" >/tmp/remote-install.out 2>&1; then
    grep -v "^$UDID " "$DONE" 2>/dev/null > "$DONE.new"; echo "$UDID $BUILD" >> "$DONE.new"; mv "$DONE.new" "$DONE"
    echo "$(date '+%F %T') installed $BUILD on $UDID" >> "$LOG"
  else
    echo "$(date '+%F %T') $UDID not reachable for $BUILD: $(grep -m1 -iE "error|unable|not |offline|timed" /tmp/remote-install.out | sed 's/^ *//' | cut -c1-160)" >> "$LOG"
  fi
done
