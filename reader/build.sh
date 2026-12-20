#!/bin/sh
# Build the actual app target with its embedded share extension. No team or device needed.
set -eu
cd "$(dirname "$0")/.."
mac/platform.sh
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
bucket="$PWD/target/Reader"
mkdir -p "$bucket"
for platform in iphoneos iphonesimulator; do
  dest=iOS
  if [ "$platform" = iphonesimulator ]; then dest='iOS Simulator'; fi
  log="$bucket/$platform.log"
  xcodebuild -project reader/OpenMarksReader.xcodeproj -scheme OpenMarksReader -configuration Release \
    -destination "generic/platform=$dest" -derivedDataPath "$bucket/BuildRoot" \
    CODE_SIGNING_ALLOWED=NO ARCHS=arm64 SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build >"$log" 2>&1 || {
    grep -E 'error:|BUILD FAILED' "$log" | tail -12
    exit 1
  }
  app="$bucket/BuildRoot/Build/Products/Release-$platform/OpenMarksReader.app"
  ext="$app/PlugIns/OpenMarksShare.appex"
  cmp "$app/OpenMarks-Mobile.html" reader/OpenMarks-Mobile.html
  plutil -lint "$app/Info.plist" "$ext/Info.plist"
  test "$(lipo -archs "$app/OpenMarksReader")" = arm64
  test "$(lipo -archs "$ext/OpenMarksShare")" = arm64
  test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$ext/Info.plist")" = com.apple.share-services
  echo "PASS arm64 $platform app, mobile editor resource and share extension (unsigned)"
done
