#!/bin/sh
# Builds and runs the tests of the helper's commands (control.c) with a stand-in for the Mac: control/tests/run.sh
# Any C compiler will do; nothing of macOS is needed.
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/control-tests.$$"
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
${CC:-cc} -std=c11 -D_DEFAULT_SOURCE -Wall -Wextra -Werror -fno-common -O1 -g ${SANITIZE:+-fsanitize=$SANITIZE} -pthread \
  -o "$OUT/tests" control.c tests/stub.c tests/test.c -lm
"$OUT/tests"
