"""Run with Python 3.9+ from any working directory."""
import hashlib
import json
import re
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent
plugin = root / 'telegrambooks.koplugin'
files = ['_meta.lua', 'ca.pem', 'main.lua', 'tbinbox.lua', 'tbnet.lua', 'tbupdate.lua']
version = re.search(r'version="(\d+\.\d+\.\d+)"', (plugin/'tbupdate.lua').read_text('utf8'))[1]
notes = (root/'changes.txt').read_text('utf8').strip()
assert version in (plugin/'_meta.lua').read_text('utf8') and len(notes.encode())<=800
bundle = dict(plugin='telegrambooks', format=1, version=version, notes=notes, files={})
with zipfile.ZipFile(root/'TelegramBooks.zip','w') as archive:
    for name in files + ['README.md']:
        path = (root if name=='README.md' else plugin) / name
        data = path.read_text('utf8').encode('utf8')
        if re.search(rb'\d{6,}:[\w-]{25,}',data):
            raise ValueError('Possible Telegram credential in '+name)
        entry = zipfile.ZipInfo(path.relative_to(root).as_posix(),(2026,1,1,0,0,0))
        entry.external_attr = 0o100644 << 16
        archive.writestr(entry,data,compress_type=zipfile.ZIP_DEFLATED)
        if name in files:
            bundle['files'][name]=dict(data=data.decode(),sha256=hashlib.sha256(data).hexdigest())
payload=json.dumps(bundle,ensure_ascii=False,indent=2).encode()+b'\n'
assert len(payload)<1024**2
(root/'update.json').write_bytes(payload)
print(version,len(payload))
