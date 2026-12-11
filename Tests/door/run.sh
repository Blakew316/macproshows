#!/bin/sh
# The app's line to Google Drive (Sources/DriveDoor.swift) against a stand-in for Drive that writes down every
# request it is sent: Tests/door/run.sh
# Four parts. The door is asked for a film of random bytes the way Apple's player asks, and every byte that comes
# is checked (bytes.py); the same with a public file on one of Google's own servers, when the internet is there
# (real.py). Apple's player plays a film through it: starts, skips, a sign-in that runs out, a line that drops,
# Google's daily limit (main.swift). And the Mac Studio's converter (relay/relay.py) converts one with ffmpeg
# against the same stand-in (converter.py).
# It needs a Mac with Xcode and ffmpeg (it makes its own films, about a gigabyte, and removes them), and takes about
# ten minutes. Nothing is shown and nothing is heard. KEEP=<folder> keeps the stand-in's list and the door's notes
# there. LINE="lag=150&mbps=300" makes the stand-in as slow to answer and to send as a line to Google is.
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
FAILED=0
# Every byte the door answers, against the film (its own stand-in, and the door alone).
/usr/bin/python3 Tests/door/bytes.py "$OUT/door" "$OUT" || FAILED=1
rm -f "$OUT/bytes.bin"
# The same, with a file on one of Google's own servers (it passes, saying so, where Google can't be reached).
/usr/bin/python3 Tests/door/real.py "$OUT/door" || FAILED=1
# Apple's player, through the door.
"$OUT/door" "$(cat "$OUT/port")" "$OUT/asked.jsonl" "$LINE" || FAILED=1
# The Mac Studio's converter, with ffmpeg, against the same stand-in.
/usr/bin/python3 Tests/door/converter.py "$(cat "$OUT/port")" "$OUT/asked.jsonl" "$OUT" || FAILED=1
[ -z "$KEEP" ] || { mkdir -p "$KEEP" && cp "$OUT/converter.log" "$KEEP"/ 2>/dev/null; } || true
exit "$FAILED"
