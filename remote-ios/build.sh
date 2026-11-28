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
xcrun swift make-icon.swift ../Resources/AppIcon.iconset/icon_512x512@2x.png Assets.xcassets/AppIcon.appiconset/icon.png
BUILD=$(git rev-list --count HEAD)
xcodegen generate --quiet
xcodebuild -project WoodruffRemote.xcodeproj -scheme WoodruffRemote -configuration Release \
  -destination generic/platform=iOS -derivedDataPath build/dd -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD" build -quiet
rm -rf build/WoodruffRemote.app
cp -R build/dd/Build/Products/Release-iphoneos/WoodruffRemote.app build/
# The .ipa for installing from anywhere (relay/remote.py serves it): written file by file, so no "._" files that
# iOS would take as unsigned and throw the install away.
/usr/bin/python3 - build/WoodruffRemote.app build/WoodruffRemote.ipa <<'PY'
import os, sys, zipfile
app, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out + ".new", "w", zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(app):
        for f in files:
            full = os.path.join(root, f)
            rel = os.path.join("Payload", "WoodruffRemote.app", os.path.relpath(full, app))
            if os.path.islink(full):
                info = zipfile.ZipInfo(rel)
                info.external_attr = (0o120777 << 16)
                z.writestr(info, os.readlink(full))
            else:
                z.write(full, rel)
os.replace(out + ".new", out)
PY
echo "$BUILD" > build/BUILD
echo "built Woodruff Remote $BUILD"
