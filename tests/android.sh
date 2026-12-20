#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
: "${JAVA_HOME:?Use a JDK with Java 17 support}"
classes=$(mktemp -d)
trap 'rm -rf "$classes"' EXIT
src=reader/android/app/src/main/java/org/offbydefault/openmarks
"$JAVA_HOME/bin/javac" --release 17 -d "$classes" tests/AndroidShare.java "$src/SharedLink.java"
"$JAVA_HOME/bin/java" -cp "$classes" org.offbydefault.openmarks.AndroidShare "$src/MainActivity.java"
python3 - <<'PY'
from xml.etree import ElementTree as ET
from pathlib import Path
path = Path('reader/android/app/src/main')
manifest = ET.parse(path/'AndroidManifest.xml')
ET.parse(path/'res/drawable/bookmark.xml')
assert not manifest.findall('uses-permission')
a = '{http://schemas.android.com/apk/res/android}'
assert manifest.find('application').get(a+'allowBackup') == 'false'
assert any(x.find('action').get(a+'name') == 'android.intent.action.SEND' and
           x.find('data').get(a+'mimeType') == 'text/plain'
           for x in manifest.findall('.//intent-filter'))
print('PASS Android manifest, text share declaration, no requested permissions and vector XML')
PY
