#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mac/platform.sh
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
dest="$PWD/target"
testSource=mac/Render.swift
case "${1:-render}" in
  profile-notes|profile-binary)
    kind=${1#profile-}
    title="OpenMarks Profile $kind"; flag=PROFILE; suffix="profile.$kind"
    testSource=tests/Profile.swift
    dest=$(mktemp -d "$PWD/target/profile-$kind.XXXXXX")
    python3 - "$kind" "$stage" "$dest" <<'PYTHON'
from pathlib import Path
import shutil
import sys
sys.path.insert(0, 'tests')
from large_transfer import make_fixture, make_notes
create = make_notes if sys.argv[1] == 'notes' else make_fixture
source = create(Path('target/OpenMarks.app/Contents/Helpers/openmarks'), Path(sys.argv[2]))
shutil.copyfile(source, Path(sys.argv[3])/'fixture.json')
PYTHON
    ;;
  render) title="OpenMarks Review"; flag=RENDER; suffix=review ;;
  panels|missing)
    title="OpenMarks Panels"; flag=PANELS; suffix=panels
    if [ "$1" = missing ]; then
      title="OpenMarks Recovery Test"; flag=MISSING; suffix=recoverytest
      python3 tests/make_kit.py target/exit-test
    fi
    mkdir -p target/panel-fixtures/Recovery
    cp storage/examples/guide.md storage/examples/review.md target/panel-fixtures/
    ;;
  *) echo "Choose render, panels, missing, profile-notes or profile-binary" >&2; exit 2 ;;
esac
app="$stage/$title.app"
ditto --norsrc target/OpenMarks.app "$app"
plutil -replace CFBundleIdentifier -string "org.offbydefault.OpenMarks.$suffix" "$app/Contents/Info.plist"
plutil -replace CFBundleName -string "$title" "$app/Contents/Info.plist"
mac/compile.sh -D "$flag" "$testSource" -o "$app/Contents/MacOS/OpenMarks"
codesign --force --sign - "$app"
ditto --norsrc "$app" "$dest/$title.app"
touch "$dest/$title.app"
echo "$dest/$title.app"
