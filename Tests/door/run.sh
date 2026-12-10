#!/bin/sh
# Plays a film with Apple's player through the app's line to Google Drive (Sources/DriveDoor.swift), against a
# stand-in for Drive that writes down every request it is sent: Tests/door/run.sh
# It needs a Mac with Xcode and ffmpeg (it makes its own film, about 700 MB, and removes it), and takes about six
# minutes. Nothing is shown and nothing is heard. KEEP=<folder> keeps the stand-in's list and the door's notes there.
# LINE="lag=150&mbps=300" makes the stand-in as slow to answer and to send as a line to Google is.
set -e
cd "$(dirname "$0")/../.."
OUT="${TMPDIR:-/tmp}/macproshows-door.$$"
mkdir -p "$OUT"
STANDIN=""
finish() {
  [ -z "$STANDIN" ] || kill "$STANDIN" 2>/dev/null || true
  if [ -n "$KEEP" ]; then mkdir -p "$KEEP" && cp "$OUT"/asked.jsonl* "$KEEP"/ 2>/dev/null || true; fi
  rm -rf "$OUT"
}
trap finish EXIT
FFMPEG=$(command -v ffmpeg || true)
if [ -z "$FFMPEG" ] && [ -x /opt/homebrew/bin/ffmpeg ]; then FFMPEG=/opt/homebrew/bin/ffmpeg; fi
[ -n "$FFMPEG" ] || { echo "not run: it needs ffmpeg to make its film"; exit 1; }
# Three minutes at about 30 Mbps, so the player reads well past the biggest piece: once with its index at the end
# (as ffmpeg writes it), once with it at the front.
"$FFMPEG" -v error -f lavfi -i "testsrc2=size=1920x1080:rate=24" -f lavfi -i "sine=frequency=440:sample_rate=48000" \
  -t 180 -vf "noise=alls=40:allf=t" -c:v h264_videotoolbox -b:v 30M -g 48 -c:a aac -b:a 192k "$OUT/tail.mp4"
"$FFMPEG" -v error -i "$OUT/tail.mp4" -c copy -movflags +faststart "$OUT/fast.mp4"
echo "the film: $(($(stat -f %z "$OUT/fast.mp4") / 1048576)) MB"
xcrun swiftc -swift-version 5 -O -o "$OUT/door" Sources/DrivePieces.swift Sources/DriveDoor.swift Tests/door/main.swift
/usr/bin/python3 Tests/door/standin.py "$OUT/port" "$OUT/asked.jsonl" fast="$OUT/fast.mp4" tail="$OUT/tail.mp4" &
STANDIN=$!
I=0
while [ ! -s "$OUT/port" ] && [ "$I" -lt 100 ]; do sleep 0.1; I=$((I + 1)); done
[ -s "$OUT/port" ] || { echo "the stand-in didn't start"; exit 1; }
"$OUT/door" "$(cat "$OUT/port")" "$OUT/asked.jsonl" "$LINE"
