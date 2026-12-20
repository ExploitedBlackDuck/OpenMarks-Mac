#!/bin/sh
# Compile separate test-only code and use an actual large attachment.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/TransferTests.app"
ditto --norsrc target/OpenMarks.app "$app"
mac/compile.sh -D TRANSFERS reader/SharedInbox.swift tests/MobileTests.swift tests/Recovery.swift tests/SyncTests.swift tests/ProtectedTests.swift -o "$app/Contents/MacOS/OpenMarks"
codesign --force --sign - "$app"
OM_TEST_BACKUP="${OM_TEST_BACKUP:-$tmp/encrypted.omlock}"
export OM_TEST_BACKUP
export OM_READER_TEST="${OM_READER_TEST:-$tmp/portable.omread}"
"$app/Contents/MacOS/OpenMarks" --test-mobile
if [ "${ONLY_MOBILE:-}" = "1" ]; then exit 0; fi
export OM_PORTABLE_FIXTURE="${OM_PORTABLE_FIXTURE:-$tmp/Trial}"
python3 tests/portable_fixture.py "$OM_PORTABLE_FIXTURE" "$app/Contents/Helpers/openmarks"
"$app/Contents/MacOS/OpenMarks" --test-sync
python3 "$OM_PORTABLE_FIXTURE/verify_trial.py" --protected
python3 tests/protected_exit.py "$OM_PORTABLE_FIXTURE"
export OM_PILOT_RETURN="$tmp/Return"
python3 -B tests/pilot_exchange.py "$OM_PORTABLE_FIXTURE" "$OM_PILOT_RETURN"
"$app/Contents/MacOS/OpenMarks" --test-pilot-return
PYTHONPATH=storage python3 - "$OM_TEST_BACKUP" <<'PYTEST'
import hashlib, json, sys
from pathlib import Path
from read_encrypted import recover
raw, prefs = recover(Path(sys.argv[1]).read_bytes(), 'synthetic checkpoint only')
data = json.loads(raw)
assert len(data['bookmarks']) == 4 and len(data['attachments']) == 3
assert prefs['profiles'][0]['name']=='Study' and prefs['searches'][0]['query']=='tag:news'
assert 'target' not in prefs['profiles'][0]
for f in data['attachments']:
    assert hashlib.sha256(bytes.fromhex(f['content'])).hexdigest() == f['sha256'].lower()
print('PASS independent recovery of encrypted backup, profiles, searches and attachment hashes')
PYTEST
if [ "${ONLY_SYNC:-}" = "1" ]; then exit 0; fi
python3 tests/interrupted.py "$app/Contents/Helpers/openmarks" "$tmp/interrupted"
python3 tests/large_transfer.py "$app/Contents/Helpers/openmarks" "$tmp"
"$app/Contents/MacOS/OpenMarks" --test-transfers "$tmp/big.json" "$tmp/interrupted"
