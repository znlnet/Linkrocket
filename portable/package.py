"""Package the Windows x64 local development build from verified upstream archives.
Run at the Flutter project root after creating portable/ui.html. Requires Go and Python 3.
"""
import hashlib
import os
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

from macos.version import VERSION

artifacts = {
    'windows-amd64.tar.gz': ('96736e5c2cdc5c5ad74a0fc57927f5f3461c6b80cf7941527f8a2a6a763fd3e3',
      'https://github.com/hiddify/hiddify-core/releases/download/v5.9.15/hiddify-lib-windows-amd64.tar.gz'),
    'windows.zip': ('911102b2e68f91e38c44a54081657c25c586a1f4119a809b68e24c2e382a369d',
      'https://github.com/XTLS/Xray-core/releases/download/v26.12.22/Xray-windows-64.zip')
}
downloads=Path(sys.argv[1]) if len(sys.argv)>1 else Path('build/core-archives')
downloads.mkdir(parents=True, exist_ok=True)
def digest(data):
    return hashlib.sha256(data).hexdigest()
for name,(checksum,url) in artifacts.items():
    path=downloads/name
    if not path.exists():
        subprocess.run(['curl','-fsSL','--retry','2','-o',str(path),url],check=True)
    if digest(path.read_bytes())!=checksum:
        raise ValueError('Unexpected archive digest: '+name)
if not Path('portable/ui.html').is_file() or Path('portable/ui.html').stat().st_size<1000000:
    raise SystemExit('Run python3 tool/package_portable.py after building the portable Flutter target')
out=Path('build/linkrocket-portable')
out.mkdir(parents=True,exist_ok=True)
exe=out/'Linkrocket.exe'
env=dict(os.environ,GOOS='windows',GOARCH='amd64',CGO_ENABLED='0')
subprocess.run(['go','build','-buildvcs=false','-trimpath','-ldflags=-H windowsgui -s -w','-o',str(exe.resolve()),'.'],cwd='portable',env=env,check=True)
mod=Path(subprocess.check_output(['go','list','-m','-f','{{.Dir}}','golang.org/x/sys'],cwd='portable',text=True).strip())
goRoot=Path(subprocess.check_output(['go','env','GOROOT'],text=True).strip())
flutter=Path(os.environ['FLUTTER_ROOT'])
# Reuse the copyright notice shipped with this exact offline UI on all hosts.
notices = Path('portable/ui.html').read_bytes().split(b'<script type="text/plain">')[1:]
noto = [entry.split(b'</script>', 1)[0] for entry in notices
        if b'Upstream-Name: noto-cjk' in entry[:256] and b'</script>' in entry]
if len(noto) != 1 or b'License:' not in noto[0]:
    raise SystemExit('Missing Noto CJK license in portable/ui.html')
files={
    'Linkrocket.exe':exe.read_bytes(),
    '使用说明.txt':Path('portable/使用说明.txt').read_text(encoding='utf-8').replace('{version}', VERSION).replace('\n','\r\n').encode('utf-8-sig'),
    'licenses/Hiddify-App.md':Path('LICENSE.md').read_bytes(),
    'licenses/Hiddify-Core.md':Path('hiddify-core/LICENSE.md').read_bytes(),
    'licenses/Flutter.txt':(flutter/'LICENSE').read_bytes(),
    'licenses/Flutter-NOTICES.txt':Path('build/web/assets/NOTICES').read_bytes(),
    'licenses/circle_flags.txt':Path('third_party/circle_flags/LICENSE').read_bytes(),
    'licenses/Go.txt':(goRoot/'LICENSE').read_bytes(),
    'licenses/Go-x-sys.txt':(mod/'LICENSE').read_bytes(),
    'licenses/Noto-CJK.txt':noto[0].replace(b'<\\/script', b'</script'),
    'licenses/Roboto.txt':(flutter/'bin/cache/artifacts/material_fonts/Roboto_LICENSE.txt').read_bytes(),
    'licenses/MaterialIcons.txt':(flutter/'bin/cache/artifacts/material_fonts/MaterialIcons_LICENSE.txt').read_bytes(),
    'licenses/Sources.txt':(f'Linkrocket {VERSION} Windows portable, corresponding source in https://github.com/znlnet/Linkrocket/tree/linkrocket\n'
    'https://github.com/hiddify/hiddify-app/tree/v5.9.15\n'
    'https://github.com/hiddify/hiddify-core/tree/v5.9.15\n'
    'https://github.com/XTLS/Xray-core/tree/v26.12.22\n'
    'https://github.com/golang/sys/tree/v0.39.0\n'
    'https://github.com/flutter/flutter/tree/3.38.5\n'+
    '\n'.join(chk+'  '+url for chk,url in artifacts.values())).encode()
}
with tarfile.open(downloads/'windows-amd64.tar.gz') as arc:
    for item in arc.getmembers():
        n=Path(item.name).name
        if n in ('HiddifyCore.exe','hiddify-core.dll','libcronet.dll') and item.isfile():
            files['core/'+n]=arc.extractfile(item).read()
with zipfile.ZipFile(downloads/'windows.zip') as arc:
    for name in ('xray.exe','geoip.dat','geosite.dat'):
        files['core/'+name]=arc.read(name)
    files['licenses/Xray-Core.txt']=arc.read('LICENSE')
for name in ('HiddifyCore.exe','hiddify-core.dll','libcronet.dll','xray.exe'):
    if files['core/'+name][:2]!=b'MZ':
        raise ValueError(name)
files['SHA256SUMS.txt']=''.join(digest(data)+'  '+n+'\n' for n,data in sorted(files.items())).encode()
target=out/f'Linkrocket-{VERSION}-Windows-x64-portable.zip'
with zipfile.ZipFile(target,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
    for n,data in sorted(files.items()):
        z.writestr('Linkrocket/'+n,data)
with zipfile.ZipFile(target) as z:
    assert z.testzip() is None
    for n,data in files.items():
        assert z.read('Linkrocket/'+n)==data
print(target, target.stat().st_size,digest(target.read_bytes()))
