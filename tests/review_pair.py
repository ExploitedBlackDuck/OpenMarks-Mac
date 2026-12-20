"""Check release artwork without a desktop. --launch runs only the isolated review target."""
from pathlib import Path
import argparse
import plistlib
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--launch', action='store_true', help='Run in an interactive macOS session')
args = parser.parse_args()
with tempfile.TemporaryDirectory() as tmp:
    stage = Path(tmp)
    subprocess.run(['ditto','-xk',root/'target/OpenMarks-Mac-dev.zip',stage],check=True)
    app = stage/'OpenMarks.app'
    review = stage/'OpenMarks Review.app'
    subprocess.run(['ditto','--norsrc','--noextattr',root/'target'/review.name,review],check=True)
    master = stage/'expected.icns'
    subprocess.run(['sh','mac/icon.sh',master,stage/'brand.png'],cwd=root,check=True)
    for bundle,suffix in [(app,'dev'),(review,'review')]:
        subprocess.run(['codesign','--verify','--strict','--deep',bundle],check=True)
        info = plistlib.loads((bundle/'Contents/Info.plist').read_bytes())
        if info['CFBundleIdentifier'] != 'org.offbydefault.OpenMarks.' + suffix:
            raise RuntimeError('Unexpected bundle identity')
        if info['CFBundleIconFile'] != 'OpenMarks.icns':
            raise RuntimeError('Missing icon declaration')
        resources = bundle/'Contents/Resources'
        if (resources/'OpenMarks.icns').read_bytes() != master.read_bytes():
            raise RuntimeError('Packaged icon differs from the rebuilt artwork')
        if (resources/'OpenMarks.html').read_bytes() != (app/'Contents/Resources/OpenMarks.html').read_bytes():
            raise RuntimeError('Review app needs to be rebuilt with the current interface')
    print('PASS signed app pair, matching interfaces and exact ten-representation icon rebuild')
    if args.launch:
        subprocess.run([review/'Contents/MacOS/OpenMarks'],check=True,timeout=240)
        report = (stage/'visual-tests/results.txt').read_text()
        print(report)
        if 'ERROR ' in report or 'keyboard focus' not in report or 'PASS mobile layout' not in report:
            raise RuntimeError('Incomplete native review')
