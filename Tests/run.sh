#!/bin/sh
# Builds and runs the tests of the Swift that needs neither a Mac's nor an iPhone's own frameworks: Tests/run.sh
# That's the line between the phone and the Mac Pro (Shared/) and the parts of the Mac Pro's app that only work
# things out (PURE, below): its key names, the phone's commands as the helper's lines, its line to the helper, its
# reading of its network.
# On the Mac Studio it uses Xcode's Swift; anywhere else, the swiftc on the PATH. `Tests/run.sh Wire` runs only the
# tests with "Wire" in their names.
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/macproshows-tests.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
if command -v xcrun >/dev/null 2>&1; then SWIFTC="xcrun swiftc"; else SWIFTC=swiftc; fi
PURE="Sources/Keys.swift Sources/Commands.swift Sources/Lan.swift Sources/HelperLine.swift"
$SWIFTC -swift-version 5 -O -o "$OUT/tests" Shared/*.swift $PURE Tests/*.swift
# The helper itself with a stand-in for the Mac (control/tests/serve.c), for the tests of the app and it together.
if command -v "${CC:-cc}" >/dev/null 2>&1; then
  ${CC:-cc} -std=c11 -D_DEFAULT_SOURCE -fno-common -O1 -pthread -o "$OUT/helper" control/control.c control/tests/stub.c control/tests/serve.c -lm
  HELPER="$OUT/helper"
  export HELPER
fi
"$OUT/tests" "$@"
