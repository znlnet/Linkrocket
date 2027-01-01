"""Check a signed Linkrocket ARM64 APK with the installed Android SDK."""
import hashlib
import gzip
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import zipfile

def check(ok, description):
    if not ok:
        raise SystemExit("Failed check: " + description)
    print("OK", description)

def verify(apk):
    sdk = Path(os.getenv('ANDROID_HOME') or os.environ['ANDROID_SDK_ROOT'])
    base = sdk / "build-tools"
    packages = sorted((p for p in base.iterdir() if re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', p.name)),
                      key=lambda p: tuple(map(int, p.name.split('.'))))
    tools = packages[-1]
    def sdktool(name, *args):
        suffix = ('.bat' if name == 'apksigner' else '.exe') if os.name=='nt' else ''
        return subprocess.check_output([str(tools / (name+suffix)), *args, str(apk)], text=True,
                                       encoding='utf-8', errors='replace')
    signature=sdktool("apksigner","verify","--verbose","--print-certs")
    print(signature)
    check(re.search(r"Verified using v[23] scheme.*: true",signature), "signature v2 or newer")
    sdktool("zipalign","-c","-P","16","4")
    check(True,"APK alignment")
    info=sdktool("aapt","dump","badging")
    for line in info.splitlines():
        if line.startswith(('package:', 'sdkVersion:', 'targetSdkVersion:', 'application-label:',
                           'launchable-activity:', 'native-code:')):
            print(line)
    check("package: name='dev.linkrocket.client'" in info, "application ID")
    check("application-label:'Linkrocket'" in info, "application name")
    spec = (Path(__file__).resolve().parents[1] / 'pubspec.yaml').read_text(encoding='utf-8')
    version, number = re.search(r'^version: (\d+\.\d+\.\d+)\+(\d+)$', spec, re.M).groups()
    check(f"versionName='{version}'" in info and f"versionCode='{number}'" in info, f"version {version} ({number})")
    check("launchable-activity: name='com.hiddify.hiddify.MainActivity'" in info, "launcher activity")
    check("sdkVersion:'24'" in info, "minimum SDK 24")
    check("targetSdkVersion:'36'" in info, "target SDK 36")
    check("android.permission.REQUEST_INSTALL_PACKAGES" not in info, "no package installation permission")
    tool=sdk/'cmdline-tools/latest/bin'/('apkanalyzer.bat' if os.name=='nt' else 'apkanalyzer')
    xml=subprocess.check_output([str(tool),"manifest","print",str(apk)],encoding='utf-8')
    import xml.etree.ElementTree as et
    manifest=et.fromstring(xml)
    android='{http://schemas.android.com/apk/res/android}'
    app=manifest.find('application')
    check(app.get(android+'debuggable','false')=='false', 'no debugger in release build')
    check(app.get(android+'name')=='com.hiddify.hiddify.Application','application startup class')
    services=app.findall('service')
    check(any(s.get(android+'name')=='com.hiddify.hiddify.bg.VPNService'
              and s.get(android+'permission')=='android.permission.BIND_VPN_SERVICE'
              and s.get(android+'exported')=='false' for s in services), 'VPN service declaration')
    with zipfile.ZipFile(apk) as z:
        check(z.testzip() is None,"archive CRCs")
        content=set(z.namelist())
        prefix='assets/flutter_assets/assets/linkrocket_rules/'
        profiles=json.loads(z.read(prefix+'index.json'))['profiles']
        check(len(profiles)==14,'14 routing choices')
        extra=json.loads(gzip.decompress(z.read(prefix+'enhanced.json.gz')))
        check([(b['kind'],b['dest'],len(b['values'])) for b in extra] ==
              [('domain','direct',108097),('domain','proxy',4537)], 'optional routing lists')
        check(prefix+'Routing-loyal.txt' in content, 'Loyalsoldier license')
        for profile in profiles:
            blocks=json.loads(gzip.decompress(z.read(prefix+profile+'.json.gz')))
            check(sum(len(b['values']) for b in blocks)==profiles[profile]['count'],profile+' rule count')
        libs={n for n in content if n.startswith('lib/') and n.endswith('.so')}
        check({n.split('/')[1] for n in libs}=={'arm64-v8a'},'only ARM64 native libraries')
        check({'libapp.so','libflutter.so','libhiddify-core.so'}.issubset({Path(p).name for p in libs}),
              "Flutter, AOT app and Hiddify core present")
        for path in sorted(libs):
            f=Path(path).name
            with z.open(path) as stream:
                header=stream.read(64)
                check(header[:6]==b'\x7fELF\x02\x01' and header[18:20]==b'\xb7\x00',f+' is ARM64')
                offset=struct.unpack_from('<Q',header,32)[0]
                stride,count=struct.unpack_from('<HH',header,54)
                stream.seek(offset)
                phdr=[stream.read(stride) for _ in range(count)]
                alignments=[struct.unpack_from('<Q',h,48)[0] for h in phdr if struct.unpack_from('<I',h)[0]==1]
                check(alignments and min(alignments)>=16384,f+' ELF segment alignment >= 16 KB')
        check({'assets/flutter_assets/LICENSE.md','assets/flutter_assets/hiddify-core/LICENSE.md'}.issubset(content),
              'license assets')
        dex=[z.read(n) for n in content if re.fullmatch(r'classes\d*\.dex',n)]
        for cls in ['com/hiddify/hiddify/Application','com/hiddify/hiddify/MainActivity',
                    'com/hiddify/hiddify/bg/VPNService','io/flutter/plugins/GeneratedPluginRegistrant']:
            check(any(('L'+cls+';').encode() in b for b in dex),cls+' in DEX')
    with apk.open('rb') as f:
        print('SHA-256',hashlib.file_digest(f,'sha256').hexdigest())

if __name__=='__main__':
    verify(Path(sys.argv[1]).resolve())
