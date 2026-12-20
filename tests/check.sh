#!/bin/sh
# Run from a clean source checkout. Pass the parent of node_modules.
set -eu
: "${1:?Pass a project directory with linkedom 0.18.12 installed}"
modules=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
mac/platform.sh
mkdir -p target
clang -Wall -Wextra -Werror tests/PublicPage.c mac/PublicPage.c -lcurl -o target/test-public-page
target/test-public-page
cargo fmt --check
rustfmt --edition 2024 --check mac/pack_icon.rs
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
cargo build --offline --locked
python3 tests/test_store.py
python3 tests/test_exit.py
python3 portable/check.py
python3 -B tests/test_protected_pilot.py
python3 storage/check_recovery.py
node prototype/test-ui.cjs "$modules"
mac/build.sh
tmpreader=$(mktemp -d)
trap 'rm -rf "$tmpreader"' EXIT
OM_MODULES="$modules" OM_READER_TEST="$tmpreader/sample.omread" tests/transfers.sh
node tests/reader.cjs "$modules" "$tmpreader/sample.omread"
rm -rf "$tmpreader"
trap - EXIT
node tests/ui.cjs "$modules"
node tests/browser_import.cjs
swiftc -module-cache-path "$PWD/target/swift-cache" -D HOST_TEST -warnings-as-errors mac/Exchange.swift mac/Host.swift -o target/test-browser-host
node tests/sharing.cjs
node tests/extension.cjs "$modules"
swiftc -module-cache-path "$PWD/target/swift-cache" -parse-as-library -target arm64-apple-macosx26.0 tests/Safari.swift -o target/checkSafari
target/checkSafari "$PWD/target/OpenMarks.app/Contents/Resources/Extensions/Safari"
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
python3 tests/make_kit.py "$folder/kit"
ditto -x -k target/OpenMarks-Mac-dev.zip "$folder"
mac/platform.sh "$folder/OpenMarks.app"
codesign --verify --deep --strict "$folder/OpenMarks.app"
python3 - "$folder" <<'RECOVERYTEST'
from pathlib import Path
import sys,subprocess,zipfile
root = Path(sys.argv[1])
with zipfile.ZipFile(root/"OpenMarks.app/Contents/Resources/OpenMarks-Recovery.zip") as z:
    assert not z.testzip() and len(z.namelist()) == 9
    z.extractall(root)
subprocess.run([sys.executable,"-B","-S",root/"Recovery/recover.py",root/"kit/Revision-2","--output",root/"Recovered"], check=True)
assert (root/"Recovered/COMPLETE").is_file()
print("PASS extracted Mac recovery tools and app-free read without site packages")
RECOVERYTEST
iconutil -c iconset -o "$folder/Verify.iconset" "$folder/OpenMarks.app/Contents/Resources/OpenMarks.icns"
for pt in 16 32 128 256 512; do
  for suffix in "" "@2x"; do
    png="$folder/Verify.iconset/icon_${pt}x${pt}${suffix}.png"
    px=$pt
    if [ -n "$suffix" ]; then px=$((pt * 2)); fi
    test "$(sips -g pixelWidth "$png" | awk '/pixelWidth:/{print $2}')" = "$px"
    test "$(sips -g pixelHeight "$png" | awk '/pixelHeight:/{print $2}')" = "$px"
  done
done
echo "PASS all ten packaged icon sizes, 16 through 1024 pixels"
"$folder/OpenMarks.app/Contents/MacOS/OpenMarks" --self-test
echo "PASS extracted development ZIP and signature"
