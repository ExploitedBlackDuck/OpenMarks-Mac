"""Generate a synthetic exchange exactly at the Mac file picker limit."""
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time

from test_store import sample

LIMIT = 128 * 1024 * 1024


def measure(cli, *args, source=None, dest=None):
    start = time.monotonic()
    with open(source or os.devnull, 'rb') as inp, open(dest or os.devnull, 'wb') as out:
        proc = subprocess.Popen([cli, *args], stdin=inp, stdout=out)
        _, status, usage = os.wait4(proc.pid, 0)
        proc.returncode = os.waitstatus_to_exitcode(status)
        if proc.returncode:
            raise subprocess.CalledProcessError(proc.returncode, proc.args)
    scale = 1048576 if sys.platform == 'darwin' else 1024
    print(f'{args[0]} took {time.monotonic()-start:.3f} s, '
          f'helper peak RSS {usage.ru_maxrss / scale:.1f} MiB', flush=True)


def make_fixture(cli, root):
    source, exchange = root/'seed.sqlite', root/'big.json'
    state = json.loads(subprocess.check_output([cli, 'init', source]))
    request = dict(state, op='import', items=[sample(0), sample(1)])
    subprocess.run([cli, 'apply', source], input=json.dumps(request).encode(),
                   stdout=subprocess.DEVNULL, check=True)
    with sqlite3.connect(source) as db:
        db.execute("INSERT INTO attachments VALUES('big','bm-a','full.bin','application/octet-stream',?,?)",
                   (hashlib.sha256(b'').hexdigest(), b''))
    # Two hex digits per byte. Account for variable IDs, escaping and the final newline.
    length, odd = divmod(LIMIT - len(subprocess.check_output([cli, 'export', source])), 2)
    payload = (bytes(range(256)) * ((length + 255)//256))[:length]
    with db:
        db.execute('UPDATE attachments SET content=?,sha256=?',
                   (payload, hashlib.sha256(payload).hexdigest()))
        if odd:
            db.execute("UPDATE bookmarks SET notes_md=notes_md||'!' WHERE id='bm-a'")
    db.close()
    with exchange.open('xb') as out:
        subprocess.run([cli, 'export', source], stdout=out, check=True)
    assert exchange.stat().st_size == LIMIT
    return exchange


def make_notes(cli, root):
    source, exchange = root/'seed.sqlite', root/'big.json'
    subprocess.run([cli, 'init', source], check=True, stdout=subprocess.DEVNULL)
    count = 2048
    with sqlite3.connect(source) as db:
        db.execute('UPDATE library SET revision=1')
        db.executemany(
            """INSERT INTO bookmarks(id,title,original_url,collection_id,status,created,modified,favorite,revision)
               VALUES(?,?,?,'unsorted','read','2026-12-12','2026-12-12',0,1)""",
            [(f'b{i:04d}', f'Title {i}', f'https://example.org/{i}') for i in range(count)])
    length, extra = divmod(LIMIT - len(subprocess.check_output([cli, 'export', source])), count)
    with db:
        db.execute('UPDATE bookmarks SET notes_md=?', ('notes ' * (length//6) + 'x' * (length%6),))
        db.execute("UPDATE bookmarks SET notes_md=notes_md||? WHERE id='b0000'", ('e' * extra,))
    db.close()
    measure(cli, 'export', source, dest=exchange)
    assert exchange.stat().st_size == LIMIT
    return exchange


def compare(first, second):
    with first.open('rb') as a, second.open('rb') as b:
        while chunk := a.read(1024 * 1024):
            assert b.read(len(chunk)) == chunk
        assert not b.read(1)


def run(cli, root, notes=False):
    exchange = make_notes(cli, root) if notes else make_fixture(cli, root)
    trial, summary = root/'trial.sqlite', root/'summary.json'
    subprocess.run([cli, 'init', trial], stdout=subprocess.DEVNULL, check=True)
    measure(cli, 'stage', trial, source=exchange, dest=summary)
    assert json.loads(summary.read_text())['count'] == (2048 if notes else 2)
    trial.unlink()
    db, folder = root/'restored.sqlite', root/'copies'
    folder.mkdir()
    subprocess.run([cli, 'init', db], stdout=subprocess.DEVNULL, check=True)
    measure(cli, 'restore', db, source=exchange)
    out = root/'restored.json'
    measure(cli, 'export', db, dest=out)
    compare(exchange, out)
    measure(cli, 'publish', db, folder)
    measure(cli, 'verify', db, folder)
    generation, = folder.iterdir()
    measure(cli, 'read-copy', generation, dest=out)
    compare(exchange, out)
    label = '2,048 text records' if notes else 'binary attachment'
    print(f'PASS 128 MiB exchange ({label}), preview, exact restore, verified generation and read-copy')


if __name__ == '__main__':
    run(Path(sys.argv[1]), Path(sys.argv[2]), notes='--notes' in sys.argv[3:])
