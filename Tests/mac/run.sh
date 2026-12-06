#!/bin/sh
# Runs the Mac Pro's screen code for real on this Mac: Tests/mac/run.sh
# What Sources/Display.swift asks of macOS and IOKit can't be checked anywhere but on a Mac (Tests/run.sh has what
# it works out, which can). For a few seconds each screen here is set to another mode and back, as the phone's
# Wake Display button has the Mac Pro do: not something to run on a Mac somebody is looking at.
set -e
cd "$(dirname "$0")/../.."
OUT="${TMPDIR:-/tmp}/macproshows-mac.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
xcrun swiftc -swift-version 5 -O -o "$OUT/screens" Sources/Screens.swift Sources/Display.swift Tests/mac/main.swift
"$OUT/screens"
