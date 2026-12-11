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
# An older macOS has older Swift libraries than this Mac's, and an app that asks one of them for something it
# doesn't have dies before it opens; opening it on this Mac can't show that. The copies carried here are the oldest
# there are, so everything the app asks of a Swift library has to be in its carried copy, or nothing is built.
# (CoreMedia's own functions and names are the known case: this SDK has them asked of Swift's CoreMedia library
# whatever the linker is told, so the app finds them by name instead: `Core` in Sources/Player.swift.)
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
# The same for macOS's own libraries, where nothing older can be carried along to compare with: everything the app
# asks of them before it starts has to be on the list of what a build seen open on the Mac Pro asked (asked.txt,
# which says how a line is added). Which library a name is asked of is the SDK's choice, so the list goes with one
# SDK; with another, nothing is compared here and publish.sh won't hand the build to the Mac Pro.
SDK=$(xcrun --show-sdk-version)
LISTED=$(sed -n 's/^# sdk //p' asked.txt)
if [ "$SDK" = "$LISTED" ]; then
  B="$OUT/Contents/MacOS/Shows"
  { otool -arch x86_64 -l "$B" | awk '/^ *cmd /{ on = ($2 == "LC_LOAD_DYLIB") } on && $1 == "name" { print "library", $2 }'
    nm -arch x86_64 -m -u "$B" | grep -v "(from libswift" | grep -v "weak external" \
      | awk '{ for (i = 2; i < NF; i++) if ($i == "(from") print $(i - 1), substr($(i + 1), 1, length($(i + 1)) - 1) }'
  } | sort -u > build/asks.txt
  grep -v '^#' asked.txt | grep . | sort -u > build/listed.txt
  NEW=$(comm -23 build/asks.txt build/listed.txt)
  rm -f build/asks.txt build/listed.txt
  if [ -n "$NEW" ]; then
    echo "asked of macOS before the app starts, and not on the list of what the Mac Pro's macOS is known to have (asked.txt):"
    echo "$NEW"
    echo "not built: the Mac Pro might not be able to open this"
    exit 1
  fi
  touch build/compared
else
  echo "asked.txt was read with the macOS SDK $LISTED and this is $SDK: what the app asks of macOS isn't compared here"
fi
# Ad hoc. (Signing with the team's development certificate made a build macOS killed at launch, "Code Signature
# Invalid", in build 24; it went back to ad hoc in build 25.)
codesign --force --deep --sign - "$OUT"
codesign --verify --deep --strict "$OUT"
echo "built $OUT"
