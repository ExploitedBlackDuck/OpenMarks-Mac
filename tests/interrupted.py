"""Leave an uncommitted write on disk in a disposable profile for the Mac restart test."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys

from test_store import sample


def interrupt(database):
    # Force dirty pages out of SQLite's cache before the process exits. There
    # must be no COMMIT, connection close, or cleanup of the rollback journal.
    conn = sqlite3.connect(database)
    conn.executescript("""
        PRAGMA journal_mode=DELETE;
        PRAGMA cache_size=5;
        PRAGMA cache_spill=ON;
        BEGIN IMMEDIATE;
        UPDATE library SET revision=2;
        UPDATE bookmarks SET title='Incomplete edit',revision=2,
            notes_md=hex(zeroblob(200000)) WHERE id='bm-a';
        DELETE FROM bookmarks WHERE id='bm-b';
    """)
    os._exit(19)


def prepare(cli, directory):
    directory.mkdir()
    database = directory / 'Library.sqlite'
    state = json.loads(subprocess.check_output([cli, 'init', database]))
    request = dict(state, op='import', items=[sample(0), sample(1)])
    saved = json.loads(subprocess.check_output([cli, 'apply', database],
                                               input=json.dumps(request).encode()))
    prefs = dict(initialized=True, seenLibrary=saved['library'], seenRevision=saved['revision'])
    (directory/'Preferences.json').write_text(json.dumps(prefs))
    (directory/'Expected.json').write_bytes(subprocess.check_output([cli, 'export', database]))
    result = subprocess.run([sys.executable, __file__, '--interrupt', database], timeout=15)
    assert result.returncode == 19
    journal = Path(str(database) + '-journal')
    assert journal.stat().st_size > 512 and journal.read_bytes()[:8] != bytes(8)
    original = journal.read_bytes()
    view = subprocess.run([cli, 'inspect', database], capture_output=True)
    assert view.returncode != 0 and journal.read_bytes() == original
    print('PASS interrupted transaction reproduced with a pending rollback and read-only inspection')


if __name__ == '__main__':
    if sys.argv[1] == '--interrupt':
        interrupt(Path(sys.argv[2]))
    else:
        prepare(Path(sys.argv[1]), Path(sys.argv[2]))
