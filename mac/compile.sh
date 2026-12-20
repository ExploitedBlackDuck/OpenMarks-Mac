#!/bin/sh
set -eu
mac/platform.sh
argon="${ARGON2_PREFIX:-/opt/homebrew/opt/argon2}"
if [ ! -f "$argon/lib/libargon2.a" ]; then argon=$(brew --prefix argon2); fi
obj=$(mktemp)
trap 'rm -f "$obj"' EXIT
clang -target arm64-apple-macosx26.0 -Wall -Wextra -Werror -c mac/PublicPage.c -o "$obj"
swiftc -target "arm64-apple-macosx26.0" -module-cache-path "${SWIFT_MODULECACHE_PATH:-$PWD/target/swift-cache}" -warnings-as-errors -I "$argon/include" -import-objc-header mac/Bridge.h "$argon/lib/libargon2.a" "$obj" -lcurl mac/main.swift mac/Demo.swift reader/ReaderFile.swift mac/ReaderExport.swift mac/Mobile.swift mac/Tools.swift mac/Exchange.swift mac/Sync.swift mac/SyncFiles.swift mac/Connect.swift mac/Protection.swift mac/Actions.swift "$@"
