#!/bin/sh
# Runs relay.py on this Mac (the Mac Studio) at login, kept running: ./relay/install.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
PLIST=~/Library/LaunchAgents/com.blakew316.macproshows.relay.plist
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.blakew316.macproshows.relay</string>
  <key>ProgramArguments</key><array><string>/usr/bin/python3</string><string>$HERE/relay.py</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
</dict></plist>
PL
launchctl bootout gui/$(id -u) "$PLIST" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "$PLIST"
echo "relay running on port 8790"
