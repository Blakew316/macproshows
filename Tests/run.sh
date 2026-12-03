#!/bin/sh
# Builds and runs the tests of the Swift that needs neither a Mac's nor an iPhone's own frameworks: Tests/run.sh
# On the Mac Studio it uses Xcode's Swift; anywhere else, the swiftc on the PATH. `Tests/run.sh Wire` runs only the
# tests with "Wire" in their names.
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/macproshows-tests.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
if command -v xcrun >/dev/null 2>&1; then SWIFTC="xcrun swiftc"; else SWIFTC=swiftc; fi
$SWIFTC -swift-version 5 -O -o "$OUT/tests" Shared/*.swift Tests/*.swift
"$OUT/tests" "$@"
