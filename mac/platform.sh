#!/bin/sh
# Keep the Mac release and its tests on the same native architecture.
set -eu
if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
  echo 'OpenMarks Mac builds and tests require an Apple silicon Mac running natively.' >&2
  exit 1
fi
if [ "$#" -eq 1 ]; then
  for bin in MacOS/OpenMarks Helpers/openmarks Helpers/openmarks-browser; do
    test "$(lipo -archs "$1/Contents/$bin")" = arm64 || { echo "Unexpected architecture in $bin" >&2; exit 1; }
  done
  echo 'PASS Apple silicon app, Rust helper and browser host (arm64)'
fi
