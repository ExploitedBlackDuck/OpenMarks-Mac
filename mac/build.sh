#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mac/platform.sh
cargo build --offline --locked --release
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/OpenMarks.app"
out="$app/Contents"
mkdir -p "$out/MacOS" "$out/Helpers" "$out/Resources"
cp mac/Demo.json mac/Argon2-LICENSE.txt reader/OpenMarks-Reader.html reader/OpenMarks-Mobile.html "$out/Resources/"
cp mac/Info.plist "$out/"
python3 storage/pack.py "$out/Resources/OpenMarks-Recovery.zip"
mac/icon.sh "$out/Resources/OpenMarks.icns" "$stage/brand.png"
for edition in Safari Firefox Chromium; do
  ext="$out/Resources/Extensions/$edition"
  mkdir -p "$ext"
  cp browser/*.js browser/popup.html browser/manifest.json "$ext/"
  cp "$stage/brand.png" "$ext/icon.png"
done
python3 - "$ext/manifest.json" "$out/Resources/Extensions/Safari" <<'PY'
import json,sys,pathlib
p=pathlib.Path(sys.argv[1])
manifest=json.loads(p.read_text())
del manifest["browser_specific_settings"]
p.write_text(json.dumps(manifest,indent=2))
safari=pathlib.Path(sys.argv[2])
manifest["permissions"]=["activeTab"]
manifest["optional_permissions"]=["tabs"]
manifest["description"]="Review Safari pages and save a capture file for the OpenMarks Inbox."
(safari/"manifest.json").write_text(json.dumps(manifest,indent=2))
html=safari/"popup.html"
html.write_text(html.read_text().replace('<html lang="en">','<html lang="en" data-exchange="file">'))
PY
cp target/release/openmarks "$out/Helpers/"
python3 ui/assemble.py "$out/Resources/OpenMarks.html" "$stage/brand.png"
mac/compile.sh -o "$out/MacOS/OpenMarks"
swiftc -target "arm64-apple-macosx15.0" -module-cache-path "$PWD/target/swift-cache" -warnings-as-errors mac/Exchange.swift mac/Host.swift -o "$out/Helpers/openmarks-browser"
codesign --force --sign - "$out/Helpers/openmarks-browser"
codesign --force --sign - "$out/Helpers/openmarks"
codesign --force --sign - "$app"
mac/platform.sh "$app"
codesign --verify --deep --strict "$app"
"$out/MacOS/OpenMarks" --self-test

ditto --norsrc --noextattr "$app" target/OpenMarks.app
# ditto preserves the old bundle directory timestamp on incremental builds.
# Let macOS notice a changed icon without resetting system icon caches.
touch target/OpenMarks.app
ditto -c -k --norsrc --keepParent "$app" target/OpenMarks-Mac-dev.zip
# File providers can immediately attach FinderInfo to the working copy.
# Strict verification runs on the staged bundle above and the extracted ZIP in tests.
codesign --verify --deep target/OpenMarks.app
