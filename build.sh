#!/bin/sh
# Builds Shows.app for macOS 10.13 (High Sierra) on Intel, on a Mac with Xcode: ./build.sh
# Out: build/Shows.app (signed with the team's development certificate when there is one, else ad hoc).
set -e
cd "$(dirname "$0")"
OUT=build/Shows.app
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$OUT/Contents/Frameworks"
xcrun swiftc -O -swift-version 5 -target x86_64-apple-macos10.13 \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$OUT/Contents/MacOS/Shows" Sources/*.swift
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
# High Sierra has no Swift in the system (it came with 10.14.4): the app carries its own.
xcrun swift-stdlib-tool --copy --platform macosx --scan-executable "$OUT/Contents/MacOS/Shows" \
  --destination "$OUT/Contents/Frameworks" --source-libraries "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-5.0/macosx"
# Signed with the team's development certificate when this Mac has one (the one Xcode keeps for the family's apps),
# so the Mac Pro keeps its permissions (Accessibility, for the phone's trackpad) from one update to the next; an
# ad-hoc signature, different every build, would lose them. Ad hoc only where there's no certificate.
ID=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')
if [ -n "$ID" ] && codesign --force --deep --timestamp=none --sign "$ID" "$OUT" 2>/dev/null; then
  echo "signed with the development certificate"
else
  codesign --force --deep --sign - "$OUT"
  echo "signed ad hoc"
fi
echo "built $OUT"
