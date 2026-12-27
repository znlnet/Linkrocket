"""Offline integrity checks for the cross-built test zip. Does not evaluate Apple trust."""
import hashlib, plistlib, stat, struct, sys, zipfile
from pathlib import Path
from version import VERSION

def check(condition, problem):
    if not condition: raise ValueError(problem)

def verify_image(name, payload, info, manifest, architecture):
    if architecture=='universal':
        check(struct.unpack_from('>2I',payload,0)==(0xcafebabe,2),name+' universal binary')
        parts=[(expected,struct.unpack_from('>5I',payload,8+20*i)) for i,expected in enumerate((0x1000007,0x100000c))]
    else:
        expected={'arm64':0x100000c,'x86_64':0x1000007}[architecture]
        parts=[(expected,(struct.unpack_from('<I',payload,4)[0],0,0,len(payload),0))]
    digests=set()
    for expected,(arch,sub,offset,length,al) in parts:
        check(arch==expected and offset%16384==0,name+' CPU or slice alignment')
        code=memoryview(payload)[offset:offset+length]
        check(len(code)==length and struct.unpack_from('<2I',code)==(0xfeedfacf,expected),name+' slice')
        n=struct.unpack_from('<I',code,16)[0]
        pos=32
        start=0
        libraries=[]
        for _ in range(n):
            cmd,size=struct.unpack_from('<II',code,pos)
            if cmd==29:
                start,extent=struct.unpack_from('<II',code,pos+8)
                check(start+extent==length,name+' signature extent')
            if cmd in (12,0x80000018,0x8000001f):
                path=bytes(code[pos+24:pos+size]).split(b'\0')[0].decode()
                check(path.startswith(('/System/Library/','/usr/lib/')),name+' unresolved external library '+path)
                libraries.append(path)
            if cmd==0x32:check(struct.unpack_from('<I',code,pos+12)[0]<=0xe0000,name+' minimum OS')
            pos+=size
        if name=='MacOS/Linkrocket':
            image=bytes(code)
            for symbol in (b'_OBJC_CLASS_$_NSStatusBar',b'statusItemWithLength:',b'windowShouldClose:',b'restoreLegacy:',b'toggleProxy:',b'chooseNode:',b'chooseMode:',b'automatic:',b'quickBrowser:',b'holdProxy:',b'testNode:',b'checkUpdate:',b'setFrame:display:animate:',b'animationResizeTime:',b'linkrocketSidebar',b'_SCDynamicStoreCopyProxies',b'recoverProxy:',b'_SCPreferencesCommitChanges',b'bezierPath',b'setRepresentedObject:'):
                check(symbol in image,name+' menu entry missing '+symbol.decode())
            check(b'SecKeychainAddGenericPassword' not in image,name+' unexpectedly writes to Keychain')
            for f in ('AppKit','WebKit','Security','SystemConfiguration'):
                check(any(p.endswith('/'+f) for p in libraries),name+' missing '+f)
        if name=='Helpers/controller':
            for symbol in [b'--proxy-server=socks5://',b'--disable-quic',b'https://www.apple.com/library/test/success.html',b'https://api.github.com/repos/znlnet/Linkrocket/releases/latest']:
                check(symbol in bytes(code),'missing browser or probe control')
        if name=='Frameworks/hiddify-core.dylib':
            check(b'_parseCli\x00' in bytes(code),name+' CLI export')
        check(start>0,name+' missing signature')
        sig=code[start:]
        magic,sig_len,entries=struct.unpack_from('>III',sig)
        check(magic==0xfade0cc0 and sig_len<=extent,name+' missing embedded signature')
        blobs={}
        for j in range(entries):
            slot,where=struct.unpack_from('>II',sig,12+8*j)
            size=struct.unpack_from('>I',sig,where+4)[0]
            blobs[slot]=sig[where:where+size]
        check(0 in blobs,name+' missing CodeDirectory')
        for slot,cd in blobs.items():
            if slot not in (0,4096):continue
            magic,_,_,flags,base,ident,special,count,limit,width,typ,_,shift=struct.unpack_from('>9I4B',cd)
            check(magic==0xfade0c02 and flags&2 and limit==start,name+' invalid ad hoc CodeDirectory')
            hashfn={1:hashlib.sha1,2:hashlib.sha256}[typ]
            page=1<<shift
            check(width==hashfn().digest_size and count==(limit+page-1)//page,name+' page count')
            for j in range(count):
                chunk=code[j*page:min(limit,(j+1)*page)]
                check(hashfn(chunk).digest()==cd[base+j*width:base+(j+1)*width],name+' signed program page')
            wanted={2:blobs[2]}
            if name=='MacOS/Linkrocket':
                check(bytes(cd[ident:]).split(b'\0')[0]==b'dev.linkrocket.portable','signing identifier')
                wanted.update({1:info,3:manifest})
            for s,data in wanted.items():
                check(special>=s and hashfn(data).digest()==cd[base-s*width:base-(s-1)*width],name+' special slot '+str(s))
            digests.add(hashfn(cd).digest()[:20])
        print(name,'arm64' if arch==0x100000c else 'x86_64',count,'code pages verified')
    return digests

def verify(path, architecture='universal'):
    prefix='Linkrocket.app/Contents/'
    with zipfile.ZipFile(path) as z:
        check(len(z.namelist())==len(set(z.namelist())),'duplicate names')
        check(all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in z.namelist()),'unsafe paths')
        info=z.read(prefix+'Info.plist')
        p=plistlib.loads(info)
        check(p['CFBundleIdentifier']=='dev.linkrocket.portable' and p['CFBundleShortVersionString']==VERSION and p['CFBundleExecutable']=='Linkrocket' and p['LSMinimumSystemVersion']=='14.0','app metadata')
        icon=z.read(prefix+'Resources/Linkrocket.icns')
        check(icon[:4]==b'icns' and struct.unpack_from('>I',icon,4)[0]==len(icon),'Mac icon container')
        offset=8
        sizes={}
        while offset<len(icon):
            kind,length=struct.unpack_from('>4sI',icon,offset)
            check(length>32 and offset+length<=len(icon) and icon[offset+8:offset+16]==b'\x89PNG\r\n\x1a\n','PNG icon')
            sizes[kind]=struct.unpack_from('>II',icon,offset+24)
            offset+=length
        check(sizes.get(b'ic08')==(256,256) and sizes.get(b'ic14')==(512,512),'missing Retina icon')
        manifest=z.read(prefix+'_CodeSignature/CodeResources')
        sealed=plistlib.loads(manifest)['files2']
        check({'Resources/Linkrocket.icns','Resources/geoip.dat','Resources/geosite.dat','Resources/licenses/Hiddify-App.md','Resources/licenses/Hiddify-Core.md','Resources/licenses/Xray-Core.txt'}<=set(sealed),'resources')
        check(hashlib.sha256(z.read(prefix+'Resources/routing.json')).hexdigest()=='33a00e5c3502d8c24d4d6028aaf784587c73d2385eac77d4306d383e12b873f1','routing data')
        binaries=['MacOS/Linkrocket','Helpers/controller','Helpers/parser','Helpers/xray','Frameworks/hiddify-core.dylib']
        for n in binaries:
            f=z.getinfo(prefix+n)
            check(stat.S_ISREG(f.external_attr>>16) and (f.external_attr>>16)&0o111==0o111,n+' executable permissions')
            hashes=verify_image(n,z.read(f),info,manifest,architecture)
            if n in sealed:
                check(sealed[n]['cdhash'] in hashes,n+' nested digest')
                check(all(h.hex() in sealed[n]['requirement'] for h in hashes),n+' nested signatures')
        for n,entry in sealed.items():
            if n not in binaries:check(hashlib.sha256(z.read(prefix+n)).digest()==entry['hash2'],n+' resource hash')
        check(set(z.namelist())=={prefix+n for n in [*sealed,'Info.plist','_CodeSignature/CodeResources','MacOS/Linkrocket']}|{'使用说明.txt'},'unsealed files')
        check(z.read('使用说明.txt')==z.read(prefix+'Resources/使用说明.txt'),'user guide')
        print(len(sealed),'sealed entries, all CRCs and executable permissions verified')
    with path.open('rb') as f:print('SHA-256',hashlib.file_digest(f,'sha256').hexdigest())

if __name__=='__main__':verify(Path(sys.argv[1]),sys.argv[2] if len(sys.argv)>2 else 'universal')
