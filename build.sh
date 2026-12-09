#!/bin/sh
# Builds Shows.app for macOS 10.13 (High Sierra) on Intel, on a Mac with Xcode: ./build.sh
# Out: build/Shows.app (ad-hoc signed).
set -e
cd "$(dirname "$0")"
OUT=build/Shows.app
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$OUT/Contents/Frameworks"
# CoreMedia is named here so its own names (CMFormatDescription...) are asked of CoreMedia itself. Left to Swift's
# CoreMedia library, they are found on this Mac and not on the Mac Pro's older macOS, where the app then dies before
# it opens (build 80).
xcrun swiftc -O -swift-version 5 -target x86_64-apple-macos10.13 -framework CoreMedia \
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
# An older macOS has older Swift libraries than this Mac's, and an app that asks one of them for something it
# doesn't have dies before it opens; opening it on this Mac can't show that. The copies carried here are the oldest
# there are, so everything the app asks of a Swift library has to be in its carried copy, or nothing is built.
BAD=0
for L in "$OUT"/Contents/Frameworks/libswift*.dylib; do
  N=$(basename "$L" .dylib)
  nm -arch x86_64 -m "$OUT/Contents/MacOS/Shows" | grep "(from $N)" | grep -v "weak external" | awk '{print $3}' | sort -u > build/asked.txt
  nm -arch x86_64 -gU "$L" | awk '{for (i = 1; i <= NF; i++) if ($i ~ /^_/) { print $i; break }}' | sort -u > build/there.txt
  MISSING=$(comm -23 build/asked.txt build/there.txt)
  if [ -n "$MISSING" ]; then echo "asked of $N, which an older macOS doesn't have there:"; echo "$MISSING"; BAD=1; fi
done
rm -f build/asked.txt build/there.txt
[ "$BAD" = 0 ] || { echo "not built: an older macOS couldn't open this"; exit 1; }
# Ad hoc. (Signing with the team's development certificate made a build macOS killed at launch, "Code Signature
# Invalid", in build 24; it went back to ad hoc in build 25.)
codesign --force --deep --sign - "$OUT"
codesign --verify --deep --strict "$OUT"
echo "built $OUT"
