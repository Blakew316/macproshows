#!/bin/sh
# Builds Shows.app for macOS 10.13 (High Sierra) on Intel, on a Mac with Xcode: ./build.sh
# Out: build/Shows.app (ad-hoc signed; on the Mac Pro, right-click > Open the first time).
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
# High Sierra has no Swift in the system (it came with 10.14.4): the app carries its own.
xcrun swift-stdlib-tool --copy --platform macosx --scan-executable "$OUT/Contents/MacOS/Shows" \
  --destination "$OUT/Contents/Frameworks" --source-libraries "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift-5.0/macosx"
codesign --force --deep --sign - "$OUT"
echo "built $OUT"
