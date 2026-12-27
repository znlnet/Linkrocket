"""Build a macOS 14 universal app. Run from the project root, Python >=3.11."""
import argparse, base64, gzip, hashlib, json, os, plistlib, shutil, struct, subprocess, sys, tarfile, tempfile, zipfile
from pathlib import Path
from version import VERSION, BUILD
from cross import compile_host
from rules import compile_rules

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT/'portable/macos'
FILES = {
    'hiddify-lib-macos.tar.gz':('https://github.com/hiddify/hiddify-core/releases/download/v5.9.15/', 'ef8419cd79ddfcc940883677b9e15e73c019b599c8fb7b5aeb7cdf8e333d0437'),
    'Xray-macos-64.zip':('https://github.com/XTLS/Xray-core/releases/download/v26.12.22/', 'feb840618e02b5df981a920f19b00222c5ff939dfde8e56ac2f7b2cf5a91e6da'),
    'Xray-macos-arm64-v8a.zip':('https://github.com/XTLS/Xray-core/releases/download/v26.12.22/', 'c3557df4142391c5d10e9f05ef35bd7ed5ea0bb6e6d847eeb03ec350db2f130d'),
}
def run(*cmd,**kw):
    subprocess.run(cmd,check=True,**kw)
def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()
def download(cache):
    cache.mkdir(parents=True,exist_ok=True)
    for name,(base,sha256) in FILES.items():
        f=cache/name
        if not f.is_file():
            tmp=f.with_suffix('.part')
            run('curl','-fsSL','--retry','3','-o',tmp,base+name)
            if sha(tmp)!=sha256: raise ValueError('Invalid download: '+name)
            tmp.replace(f)
        if sha(f)!=sha256: raise ValueError('Unexpected archive contents: '+name)

def icon(out):
    # Repackage the existing PNG icon variants without modifying their pixels.
    ico=(ROOT/'windows/runner/resources/app_icon.ico').read_bytes()
    parts=[]
    tags={16:b'icp4',32:b'icp5',64:b'icp6',128:b'ic07',256:b'ic08'}
    for i in range(struct.unpack_from('<H',ico,4)[0]):
        off=6+i*16
        side=ico[off] or 256
        if side not in tags:continue
        n,start=struct.unpack_from('<II',ico,off+8)
        png=ico[start:start+n]
        if not png.startswith(b'\x89PNG'):raise ValueError('Need a PNG icon')
        parts.append(struct.pack('>4sI',tags[side],8+n)+png)
    data=b''.join(parts)
    out.write_bytes(struct.pack('>4sI',b'icns',8+len(data))+data)

def fat(output,slices):
    # Use a 16 KiB boundary for both input architectures.
    with output.open('wb') as f:
        f.write(struct.pack('>II',0xcafebabe,2))
        position=16384
        for i,path in enumerate(slices):
            with path.open('rb') as source:
                magic,cpu,sub=struct.unpack('<III',source.read(12))
                if magic!=0xfeedfacf or cpu!=[0x1000007,0x100000c][i]: raise ValueError('Bad architecture: '+str(path))
                size=path.stat().st_size
                f.seek(8+20*i)
                f.write(struct.pack('>IIIII',cpu,sub,position,size,14))
                source.seek(0)
                f.seek(position)
                shutil.copyfileobj(source,f)
                position=(position+size+16383)&~16383
    output.chmod(0o755)

def build(cache,out,temp):
    app=out/'Linkrocket.app'
    if app.exists(): raise SystemExit('Use a clean output directory')
    contents=app/'Contents'
    mac=contents/'MacOS'
    helpers=contents/'Helpers'
    res=contents/'Resources'
    libs=contents/'Frameworks'
    licenses=res/'licenses'
    for p in [mac,helpers,licenses,libs]:p.mkdir(parents=True)
    plist=dict(CFBundleDisplayName='Linkrocket',CFBundleName='Linkrocket',CFBundleExecutable='Linkrocket',
        CFBundleIdentifier='dev.linkrocket.portable',CFBundleIconFile='Linkrocket.icns',CFBundleInfoDictionaryVersion='6.0',
        CFBundlePackageType='APPL',CFBundleShortVersionString=VERSION,CFBundleVersion=BUILD,
        CFBundleDevelopmentRegion='zh_CN',CFBundleSupportedPlatforms=['MacOSX'],NSPrincipalClass='NSApplication',
        LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,LSMultipleInstancesProhibited=True,
        NSAppTransportSecurity={'NSAllowsLocalNetworking':True},
        NSHumanReadableCopyright=f'Linkrocket {VERSION} · Based on Hiddify App & Core 5.9.15 · Xray Core 26.12.22')
    (contents/'Info.plist').write_bytes(plistlib.dumps(plist))
    compile_rules(cache/'routing',res)
    icon(res/'Linkrocket.icns')
    ui=(ROOT/'portable/ui.html').read_bytes()
    if len(ui)<1000000 or b'rocketSession' not in ui:raise ValueError('Missing desktop Flutter UI')
    for arch,goarch,xname in [('x86_64','amd64','64'),('aarch64','arm64','arm64-v8a')]:
        target=temp/('parser.'+arch)
        cli=ROOT/'hiddify-core/cmd/launcher/main.c'
        macro='-DHIDDIFY_LAUNCHER_LIBRARY="../Frameworks/hiddify-core.dylib"'
        if sys.platform=='darwin':
            cc=['xcrun','clang','-O2','-arch','arm64' if arch=='aarch64' else arch,'-mmacosx-version-min=14.0']
            run(*cc,'-fblocks','-fno-objc-arc',SRC/'Linkrocket.m','-o',temp/('Linkrocket.'+arch),'-framework','Cocoa','-framework','Security','-framework','WebKit','-framework','SystemConfiguration')
        else:
            cc=['zig','cc','-target',arch+'-macos.14.0','-O2','-Wl,-headerpad,0x1000']
            compile_host(SRC/'Linkrocket.m',temp,arch)
        run(*cc,macro,cli,'-o',target)
        env=dict(os.environ,GOOS='darwin',GOARCH=goarch,CGO_ENABLED='0')
        run('go','build','-buildvcs=false','-trimpath','-ldflags=-s -w','-o',temp/('controller.'+arch),'.',cwd=ROOT/'portable',env=env)
        with zipfile.ZipFile(cache/('Xray-macos-'+xname+'.zip')) as z:
            (temp/('xray.'+arch)).write_bytes(z.read('xray'))
            for item in ['geoip.dat','geosite.dat','LICENSE']:
                dst=licenses/'Xray-Core.txt' if item=='LICENSE' else res/item
                raw=z.read(item)
                if dst.exists() and dst.read_bytes()!=raw:raise ValueError('Rule data mismatch')
                dst.write_bytes(raw)
    for name in ['Linkrocket','controller','parser','xray']:
        fat((mac if name=='Linkrocket' else helpers)/name,[temp/(name+'.'+a) for a in ('x86_64','aarch64')])
        # Only the universal file is signed. Release temporary thin copies.
        for a in ('x86_64','aarch64'):(temp/(name+'.'+a)).unlink()
    with tarfile.open(cache/'hiddify-lib-macos.tar.gz') as tar:
        info=tar.getmember('./hiddify-core.dylib')
        if not info.isfile():raise ValueError(info.name)
        dylib=libs/'hiddify-core.dylib'
        with tar.extractfile(info) as reader, dylib.open('wb') as writer:shutil.copyfileobj(reader,writer)
        dylib.chmod(0o755)
    for source,name in [('LICENSE.md','Hiddify-App.md'),('hiddify-core/LICENSE.md','Hiddify-Core.md'),('third_party/circle_flags/LICENSE','circle_flags.txt')]:
        shutil.copyfile(ROOT/source,licenses/name)
    shutil.copyfile(Path(subprocess.check_output(['go','env','GOROOT'],text=True).strip())/'LICENSE',licenses/'Go.txt')
    assets,_=json.JSONDecoder().raw_decode(ui.split(b'const assets=',1)[1].decode())
    (licenses/'Flutter-NOTICES.txt').write_bytes(gzip.decompress(base64.b64decode(assets['NOTICES'])))
    (licenses/'Bundled-UI.txt').write_bytes(b'\n'.join(chunk.split(b'</script>')[0] for chunk in ui.split(b'<script type="text/plain">')[1:]))
    (licenses/'Sources.txt').write_text(f'Linkrocket {VERSION} macOS development build\nhttps://github.com/znlnet/Linkrocket/tree/linkrocket\nhttps://github.com/hiddify/hiddify-app/tree/v5.9.15\nhttps://github.com/hiddify/hiddify-core/tree/v5.9.15\nhttps://github.com/XTLS/Xray-core/tree/v26.12.22\nhttps://github.com/flutter/flutter/tree/3.38.5\n'+''.join(sha256+'  '+url+n+'\n' for n,(url,sha256) in FILES.items()))
    (res/'使用说明.txt').write_text((SRC/'使用说明.txt').read_text().replace('{version}', VERSION))
    if sys.platform=='darwin':
        for binary in [dylib,*helpers.iterdir(),app]:
            run('codesign','--force','--sign','-',binary)
        run('codesign','--verify','--strict','--deep',app)
    else:
        run('rcodesign','sign',app)
    return app

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--cache',type=Path,default=ROOT/'build/core-archives')
    p.add_argument('--out',type=Path,default=ROOT/'build/linkrocket-mac')
    args=p.parse_args()
    out=args.out.resolve()
    cache=args.cache.resolve()
    download(cache)
    out.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as d:
        app=build(cache,out,Path(d))
    target=out/f'Linkrocket-{VERSION}-macOS-Universal.zip'
    with zipfile.ZipFile(target,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
        for f in sorted(app.rglob('*')):
            if f.is_file():z.write(f,f.relative_to(out))
        z.write(app/'Contents/Resources/使用说明.txt','使用说明.txt')
    print(target,target.stat().st_size,sha(target))
if __name__=='__main__':main()
