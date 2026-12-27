"""Create single-CPU test apps from Linkrocket's checked Universal zip.
Use an empty output directory. Never modifies the input archive or installed apps.
"""
import argparse, os, plistlib, shutil, stat, struct, subprocess, sys, tempfile, zipfile
from pathlib import Path
from version import VERSION
from check_package import verify, check

CPU={'arm64':0x100000c,'x86_64':0x1000007}
BINS=['Frameworks/hiddify-core.dylib','Helpers/parser','Helpers/xray','Helpers/controller','MacOS/Linkrocket']
PREFIX='Linkrocket.app/Contents/'

def write_one(archive,root,name,architecture):
    code=CPU[architecture]
    path=root/name
    path.parent.mkdir(parents=True,exist_ok=True)
    with archive.open(PREFIX+name) as inp, path.open('xb') as out:
        if name not in BINS:
            shutil.copyfileobj(inp,out)
            return
        check(struct.unpack('>II',inp.read(8))==(0xcafebabe,2),'Not a universal executable')
        entries=[struct.unpack('>IIIII',inp.read(20)) for i in range(2)]
        matches=[e for e in entries if e[0]==code]
        check(len(matches)==1,'Missing architecture '+name)
        _,_,offset,left,_=matches[0]
        inp.seek(offset)
        while left:
            chunk=inp.read(min(left,1024*1024))
            check(chunk,'Truncated binary')
            out.write(chunk)
            left-=len(chunk)
    path.chmod(0o755)

def build(z,dest,architecture):
    with tempfile.TemporaryDirectory(dir=dest) as temp:
        app=Path(temp)/'Linkrocket.app'
        root=app/'Contents'
        for member in z.namelist():
            if not member.startswith(PREFIX): continue
            name=member[len(PREFIX):]
            if name.startswith('_CodeSignature/'):continue
            check(not Path(name).is_absolute() and '..' not in Path(name).parts,'Invalid path')
            write_one(z,root,name,architecture)
        label='Apple 芯片（arm64）' if architecture=='arm64' else 'Intel（x86_64）'
        guide=root/'Resources/使用说明.txt'
        guide.write_text(guide.read_text().replace('macOS 通用测试版','macOS '+label+' 测试版').replace('Apple 芯片与 Intel 双架构',label+' 单架构'))
        provenance=root/'Resources/licenses/Sources.txt'
        provenance.write_text(provenance.read_text()+'\nSingle-architecture distribution: '+architecture+'\nRepacked from the universal binary without changing features.\n')
        if sys.platform=='darwin':
            for binary in [*(root/n for n in BINS[:-1]),app]:
                subprocess.run(['codesign','--force','--sign','-',binary],check=True)
            subprocess.run(['codesign','--verify','--strict','--deep',app],check=True)
        else:
            subprocess.run(['rcodesign','sign',app],check=True)
        filename=f'Linkrocket-{VERSION}-macOS-'+architecture+'.zip'
        tentative=Path(temp)/filename
        with zipfile.ZipFile(tentative,'x',zipfile.ZIP_DEFLATED,compresslevel=9) as part:
            for path in sorted(app.rglob('*')):
                if path.is_file():part.write(path,path.relative_to(temp))
            part.write(guide,'使用说明.txt')
        if sys.platform!='darwin':
            verify(tentative,architecture)
        else:
            with zipfile.ZipFile(tentative) as part: check(part.testzip() is None,'Failed CRC check')
        check(not (dest/filename).exists(),'Output exists')
        tentative.rename(dest/filename)
        print(filename,(dest/filename).stat().st_size,flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('universal',type=Path)
    p.add_argument('--out',type=Path,required=True)
    p.add_argument('--arch',choices=['both',*CPU],default='both')
    a=p.parse_args()
    a.out.mkdir(exist_ok=True,parents=True)
    if sys.platform!='darwin':verify(a.universal)
    with zipfile.ZipFile(a.universal) as z:
        for arch in (list(CPU) if a.arch=='both' else [a.arch]):
            build(z,a.out,arch)
