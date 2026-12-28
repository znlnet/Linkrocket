"""Run two real Sparkle upgrades using a loopback-only feed and disposable keys."""
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import functools
import os
import platform
import plistlib
import secrets
import sys
import tempfile
import threading
import time

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from signing import Identity, HERE, run, setup_info, compile_host, bundle_framework, archive_app, require


def main(sdk):
    if 'LINKROCKET_RELEASE_SEED' in os.environ:
        raise RuntimeError('A test must never have the release secret')
    seed = secrets.token_bytes(32)
    identity = Identity(seed)
    Identity(seed).check_previous(identity.trust)
    bundle = 'dev.linkrocket.fixture.'+secrets.token_hex(8)
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        site = root/'Feed'
        site.mkdir()
        requests=[]
        class Fixture(SimpleHTTPRequestHandler):
            def do_GET(self):
                route=self.path.split('?',1)[0]
                requests.append(route)
                # Healthy first upgrade. On the second, the feed and the
                # archive independently fail on origin, and CDN 1 lacks the ZIP.
                if route in ('/1.xml','/2.zip','/cdn1/2.zip'):
                    self.send_error(503)
                    return
                if route in ('/cdn1/1.xml','/cdn2/2.zip'):
                    self.path='/'+route.rsplit('/',1)[1]
                super().do_GET()
        server = ThreadingHTTPServer(('127.0.0.1',0),functools.partial(Fixture,directory=str(site)))
        base = 'http://127.0.0.1:'+str(server.server_port)+'/'
        threading.Thread(target=server.serve_forever,daemon=True).start()
        machine = platform.machine()
        # Compile the production host as well as the interactive test stand-in.
        compile_host(sdk, machine, HERE/'Linkrocket.m', root/'Linkrocket')
        with identity.keychain() as kc:
            for v in range(3):
                version = f'1.0.{v}'
                app = root/str(v)/'LRFixture.app'
                contents = app/'Contents'
                (contents/'MacOS').mkdir(parents=True)
                info = dict(CFBundlePackageType='APPL',CFBundleName='LRFixture',CFBundleIdentifier=bundle,
                            CFBundleVersion=version,CFBundleShortVersionString=version,
                            CFBundleExecutable='LRFixture',LSMinimumSystemVersion='14.0',
                            NSAppTransportSecurity={'NSAllowsLocalNetworking':True})
                setup_info(info,base+f'{v}.xml',identity.public)
                (contents/'Info.plist').write_bytes(plistlib.dumps(info))
                compile_host(sdk,machine,HERE/'tests/update.m',contents/'MacOS/LRFixture')
                bundle_framework(identity,kc,sdk,app)
                archive = site/f'{v}.zip'
                archive_app(identity,kc,app,archive)
                if v:
                    feed = site/f'{v-1}.xml'
                    identity.write_feed(sdk,bundle,version,version,base+archive.name,archive,feed)
                    bad_zip = root/'corrupt.zip'
                    bad_zip.write_bytes(archive.read_bytes() + b'changed')
                    signature = identity.tool(sdk, '-p', archive)
                    try:
                        identity.tool(sdk, '--verify', bad_zip, signature)
                    except ValueError:
                        print('Rejected modified archive', flush=True)
                    else:
                        raise RuntimeError('accepted altered archive')
                    bad = root/'corrupt.xml'
                    bad.write_bytes(feed.read_bytes().replace(b'Linkrocket',b'Unexpected'))
                    try:
                        identity.tool(sdk,'--verify',bad)
                    except ValueError:
                        print('Rejected modified feed',flush=True)
                    else:
                        raise RuntimeError('accepted altered feed')
        events = root/'0/events'
        run('/usr/bin/open',root/'0/LRFixture.app')
        expected = ['running 1.0.0','approve 1.0.1','restart','running 1.0.1','approve 1.0.2','restart','running 1.0.2']
        before=[]
        for i in range(120):
            time.sleep(1)
            if not events.exists(): continue
            lines=events.read_text().splitlines()
            if lines!=before:print(lines,flush=True)
            before=lines
            require(lines==expected[:len(lines)],'unexpected update sequence')
            if lines==expected:
                require(requests[:2]==['/0.xml','/1.zip'], 'healthy origin contacted mirror')
                require(requests[2:4]==['/1.xml','/cdn1/1.xml'], 'feed fallback order')
                require([r for r in requests if r.endswith('2.zip')]==['/2.zip','/cdn1/2.zip','/cdn2/2.zip'], 'ZIP fallback order')
                print('Two signed updates, origin-first feed and archive fallback, one approval each and relaunches passed.')
                break
        else:
            raise RuntimeError('Sparkle update timed out')
        server.shutdown()


if __name__=='__main__':
    main(Path(sys.argv[1]).resolve())
