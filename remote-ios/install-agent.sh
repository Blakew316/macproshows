#!/bin/sh
# Runs remote-ios/install.sh every ten minutes on the Mac Studio: ./remote-ios/install-agent.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
PLIST=~/Library/LaunchAgents/com.blakew316.macproshows.remote-install.plist
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.blakew316.macproshows.remote-install</string>
  <key>ProgramArguments</key><array><string>/bin/sh</string><string>$HERE/install.sh</string></array>
  <key>StartInterval</key><integer>600</integer>
  <key>RunAtLoad</key><true/>
</dict></plist>
PL
launchctl bootout gui/$(id -u) "$PLIST" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "$PLIST"
