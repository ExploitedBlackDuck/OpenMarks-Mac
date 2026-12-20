"""A damaged sample in a disposable app must report a stage and exit normally."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
with TemporaryDirectory() as tmp:
    subprocess.run(['ditto','-xk',root/'target/OpenMarks-Mac-dev.zip',tmp],check=True)
    app = Path(tmp)/'OpenMarks.app'
    subprocess.run(['codesign','--verify','--strict','--deep',app],check=True)
    demo = app/'Contents/Resources/Demo.json'
    demo.write_text('{"synthetic":"PRIVATE_TEST_MARKER"}')
    subprocess.run(['codesign','--force','--sign','-',app],check=True,capture_output=True)
    result = subprocess.run([app/'Contents/MacOS/OpenMarks','--self-test'],capture_output=True,
                            cwd=tmp,timeout=45)
    if result.returncode != 1 or result.stderr.strip() != b'OpenMarks self-test failed at demo validation.':
        raise RuntimeError(f'Unexpected failure status or output (status {result.returncode})')
    if b'PRIVATE_TEST_MARKER' in result.stdout or tmp.encode() in result.stdout:
        raise RuntimeError('Unexpected detail in self-test output')
    print('PASS invalid sample exits 1 with only a fixed diagnostic and no process abort')
