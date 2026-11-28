#!/bin/sh
# Builds Woodruff Remote (the iPhone remote for the Mac Pro) on the Mac Studio, signed by Xcode's account for the
# family's team, then puts it on the iPhone (install.sh). Its address and key come from ~/Developer/macproshows-keys.txt
# (never the repository). Out: remote-ios/build/WoodruffRemote.app and build/BUILD.
set -e
cd "$(dirname "$0")"
KEYS=~/Developer/macproshows-keys.txt
/usr/bin/python3 - "$KEYS" Remote.plist <<'PY'
import plistlib, sys
d = {}
for line in open(sys.argv[1]):
    if "=" in line:
        k, v = line.split("=", 1)
        if k.strip() in ("remote.url", "remote.key") and v.strip():
            d[k.strip()] = v.strip()
plistlib.dump(d, open(sys.argv[2], "wb"))
print("built in: " + ", ".join(sorted(d)))
PY
cp ../Resources/AppIcon.iconset/icon_512x512@2x.png Assets.xcassets/AppIcon.appiconset/icon.png
BUILD=$(git rev-list --count HEAD)
xcodegen generate --quiet
xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Release \
  -destination generic/platform=iOS -derivedDataPath build/dd -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD" build -quiet
rm -rf build/WoodruffRemote.app
cp -R build/dd/Build/Products/Release-iphoneos/WoodruffRemote.app build/
echo "$BUILD" > build/BUILD
echo "built Woodruff Remote $BUILD"
