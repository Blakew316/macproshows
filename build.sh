#!/bin/sh
# Builds Shows.app for macOS 10.13 (High Sierra) on Intel, on a Mac with Xcode: ./build.sh
# Out: build/Shows.app (ad-hoc signed).
set -e
cd "$(dirname "$0")"
OUT=build/Shows.app
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$OUT/Contents/Frameworks"
xcrun swiftc -O -swift-version 5 -target x86_64-apple-macos10.13 \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$OUT/Contents/MacOS/Shows" Sources/*.swift Shared/*.swift
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
sed "s/BUILD/$BUILD/" Resources/Info.plist > "$OUT/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$OUT/Contents/Resources/AppIcon.icns"
cp Resources/emblem.png "$OUT/Contents/Resources/"
# The Google client secret and the TMDB key, built in from a file on this Mac (never in the repository):
# ~/Developer/macproshows-keys.txt, lines "google.secret=..." and "tmdb.key=...".
KEYS=~/Developer/macproshows-keys.txt
if [ -f "$KEYS" ]; then
  /usr/bin/python3 - "$KEYS" "$OUT/Contents/Resources/keys.plist" <<'PY'
import plistlib, sys
d = {}
for line in open(sys.argv[1]):
    if "=" in line:
        k, v = line.split("=", 1)
        if k.strip() in ("google.secret", "tmdb.key", "remote.url", "remote.key") and v.strip():
            d[k.strip()] = v.strip()
plistlib.dump(d, open(sys.argv[2], "wb"))
print("keys built in: " + ", ".join(sorted(d)))
PY
fi
# The helper that moves the pointer and strikes keys (control/, Sources/ControlLink.swift): its version is its own
# source's fingerprint, so the Mac Pro installs it again (and asks for Accessibility again) only when that changes.
CV=$(cat control/control.c control/control.h control/backend.h control/mac.m control/Info.plist | shasum | cut -c1-12)
C="$OUT/Contents/Resources/Woodruff Watch Control.app"
mkdir -p "$C/Contents/MacOS" "$C/Contents/Resources"
xcrun clang -O2 -fobjc-arc -target x86_64-apple-macos10.13 -framework AppKit -framework ApplicationServices \
  -framework CoreFoundation -o "$C/Contents/MacOS/Control" control/control.c control/mac.m
sed "s/CONTROLVERSION/$CV/" control/Info.plist > "$C/Contents/Info.plist"
cp "$OUT/Contents/Resources/AppIcon.icns" "$C/Contents/Resources/"
codesign --force --sign - "$C"
# High Sierra has no Swift in the system (it came with 10.14.4): the app carries its own.
xcrun swift-stdlib-tool --copy --platform macosx --scan-executable "$OUT/Contents/MacOS/Shows" \
  --destination "$OUT/Contents/Frameworks" --source-libraries "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-5.0/macosx"
# Ad hoc. (Signing with the team's development certificate made a build macOS killed at launch, "Code Signature
# Invalid", in build 24; it went back to ad hoc in build 25.)
codesign --force --deep --sign - "$OUT"
codesign --verify --deep --strict "$OUT"
echo "built $OUT"
