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

# The phone remote's meeting point (remote.py), on 127.0.0.1 for Tailscale Funnel to hand on; its key made once.
KEYS=~/Developer/macproshows-keys.txt
if ! grep -q '^remote.key=' "$KEYS" 2>/dev/null; then
  printf 'remote.key=%s\n' "$(openssl rand -hex 24)" >> "$KEYS"
  chmod 600 "$KEYS"
fi
if ! grep -q '^install.key=' "$KEYS" 2>/dev/null; then
  printf 'install.key=%s\n' "$(openssl rand -hex 12)" >> "$KEYS"
fi
RPLIST=~/Library/LaunchAgents/com.blakew316.macproshows.remote.plist
cat > "$RPLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.blakew316.macproshows.remote</string>
  <key>ProgramArguments</key><array><string>/usr/bin/python3</string><string>$HERE/remote.py</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
</dict></plist>
PL
launchctl bootout gui/$(id -u) "$RPLIST" 2>/dev/null || true
launchctl bootstrap gui/$(id -u) "$RPLIST"
echo "remote meeting point running on 127.0.0.1:8792"
