"""Bundle app resources with no external scripts, styles or icon requests."""
import base64
from html.entities import html5
import json
from pathlib import Path
import sys, hashlib, re

root = Path(__file__).resolve().parent
html = (root / 'index.html').read_text()
js = '\n'.join((root / name).read_text() for name in ('icons.js', 'import.js', 'app.js', 'sharing.js', 'tools.js', 'features.js'))
names = {name[:-1]: value for name, value in html5.items() if name.endswith(';')}
js = 'const htmlNames = ' + json.dumps(names, sort_keys=True, separators=(',', ':')) + ';\n' + js
assert '</script' not in js.lower()
brand = base64.b64encode(Path(sys.argv[2]).read_bytes()).decode('ascii')
css = (root / 'app.css').read_text().replace('OM_BRAND_ASSET', brand)
page = html.replace('/* STYLES */', css).replace('/* CODE */', js)
scripts = re.findall(r'<script>(.*?)</script>', page, re.S)
assert len(scripts) == 1 and page.count('SCRIPT_HASHES') == 1
hashes = ["'sha256-" + base64.b64encode(hashlib.sha256(code.encode()).digest()).decode() + "'" for code in scripts]
Path(sys.argv[1]).write_text(page.replace('SCRIPT_HASHES', ' '.join(hashes)))
