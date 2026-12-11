#!/bin/sh
# Builds and runs the tests of the Swift that needs neither a Mac's nor an iPhone's own frameworks: Tests/run.sh
# That's the line between the phone and the Mac Pro (Shared/) and the parts of the two apps that only work things
# out (PURE, below). The Mac Pro's: its key names, the phone's commands as the helper's lines, its line to the
# helper, its reading of its network, what it makes of its screens, how it plays a film above 1080p, where it lives and how it takes a build. The iPhone's: what it reads of the Mac Pro's state, its Mac keys and
# modifiers, how it judges its lines, how its commands are made ready to go, when it asks for the Mac Pro's
# password, what it says of what it holds there, what its Wake Display button sends.
# On the Mac Studio it uses Xcode's Swift; anywhere else, the swiftc on the PATH. `Tests/run.sh Wire` runs only the
# tests with "Wire" in their names.
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/macproshows-tests.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
if command -v xcrun >/dev/null 2>&1; then SWIFTC="xcrun swiftc"; else SWIFTC=swiftc; fi
PURE="Sources/Keys.swift Sources/Commands.swift Sources/Lan.swift Sources/HelperLine.swift Sources/Screens.swift"
PURE="$PURE Sources/PlayRules.swift Sources/DrivePieces.swift Sources/Settle.swift"
PURE="$PURE remote-ios/Sources/Models.swift remote-ios/Sources/MacKeys.swift remote-ios/Sources/Route.swift"
PURE="$PURE remote-ios/Sources/PasswordOffer.swift remote-ios/Sources/Holding.swift"
PURE="$PURE remote-ios/Sources/MacCommands.swift remote-ios/Sources/Prefs.swift remote-ios/Sources/Sending.swift"
PURE="$PURE remote-ios/Sources/DisplayWake.swift"
$SWIFTC -swift-version 5 -O -o "$OUT/tests" Shared/*.swift $PURE Tests/*.swift
# The helper itself with a stand-in for the Mac (control/tests/serve.c), for the tests of the app and it together.
if command -v "${CC:-cc}" >/dev/null 2>&1; then
  ${CC:-cc} -std=c11 -D_DEFAULT_SOURCE -fno-common -O1 -pthread -o "$OUT/helper" control/control.c control/tests/stub.c control/tests/serve.c -lm
  HELPER="$OUT/helper"
  export HELPER
fi
"$OUT/tests" "$@"
