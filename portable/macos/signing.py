"""Mac release identity and authenticated Sparkle archives. No network access."""
import base64
import contextlib
from datetime import datetime, timezone
import hashlib
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization as ser
from cryptography.hazmat.primitives.asymmetric import ec, ed25519
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives.serialization import pkcs12

HERE = Path(__file__).resolve().parent
SPARKLE = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
BUNDLE = 'dev.linkrocket.portable'
BASE = 'https://github.com/znlnet/Linkrocket/releases'
ET.register_namespace('sparkle', SPARKLE)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def run(*args, **opts):
    return subprocess.run(args, check=True, **opts)


def release_seed():
    value = os.environ.pop('LINKROCKET_RELEASE_SEED', '').strip()
    require(re.fullmatch('[0-9a-fA-F]{64}', value) and len(set(value)) >= 8,
            'Set LINKROCKET_RELEASE_SEED to 32 random bytes in hexadecimal.')
    return bytes.fromhex(value)


class Identity:
    """Two domain-separated keys. The same secret must reproduce the exact certificate."""
    def __init__(self, seed):
        require(len(seed) == 32, 'Invalid release secret')
        def derive(purpose):
            return HKDF(algorithm=hashes.SHA256(), length=32,
                        salt=b'dev.linkrocket.portable/v1', info=purpose).derive(seed)
        self.update = ed25519.Ed25519PrivateKey.from_private_bytes(derive(b'sparkle-ed25519'))
        self.public = base64.b64encode(self.update.public_key().public_bytes_raw()).decode()
        self.key = ec.derive_private_key(int.from_bytes(derive(b'app-signing-p256'), 'big'), ec.SECP256R1())
        name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, 'Linkrocket Local Signing')])
        self.cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
            .serial_number(int.from_bytes(derive(b'certificate-serial')[:16], 'big'))
            .public_key(self.key.public_key())
            .not_valid_before(datetime(2026, 1, 1, tzinfo=timezone.utc))
            .not_valid_after(datetime(2046, 1, 1, tzinfo=timezone.utc))
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), True)
            .add_extension(x509.KeyUsage(True, False, False, False, False, False, False, None, None), True)
            .add_extension(x509.ExtendedKeyUsage([x509.ExtendedKeyUsageOID.CODE_SIGNING]), True)
            .sign(self.key, hashes.SHA256(), ecdsa_deterministic=True))
        self.trust = {'certificateSHA256': self.cert.fingerprint(hashes.SHA256()).hex(),
                      'sparkleEd25519': self.public}

    def check_previous(self, previous):
        require(self.trust == previous, 'Signing identity changed. Restore the original release secret.')

    @contextlib.contextmanager
    def keychain(self):
        # Only this disposable CI keychain receives the code signing identity.
        # Do not install a root certificate or change user trust settings.
        with tempfile.TemporaryDirectory() as temp:
            kc = Path(temp).resolve()/'release.keychain-db'
            before = subprocess.check_output(['security', 'list-keychains', '-d', 'user'], text=True)
            previous = [line.strip().strip('"') for line in before.splitlines() if line.strip()]
            p12 = Path(temp)/'identity.p12'
            password = secrets.token_hex(32)
            encryption = (ser.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
                .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC)
                .hmac_hash(hashes.SHA1()).build(password.encode()))
            p12.write_bytes(pkcs12.serialize_key_and_certificates(b'Linkrocket', self.key, self.cert, None, encryption))
            run('security','create-keychain','-p',password,kc)
            try:
                # SecIdentity also consults the user's keychain search list
                # when locating the private key for a signing certificate.
                run('security', 'list-keychains', '-d', 'user', '-s', kc, *previous)
                run('security','unlock-keychain','-p',password,kc)
                run('security','import',p12,'-k',kc,'-P',password,'-T','/usr/bin/codesign')
                p12.unlink()
                run('security','set-key-partition-list','-S','apple-tool:,apple:,codesign:',
                    '-s','-k',password,kc,stdout=subprocess.DEVNULL)
                run('security', 'find-identity', '-p', 'codesigning', kc)
                yield kc
            finally:
                try:
                    run('security', 'list-keychains', '-d', 'user', '-s', *previous)
                finally:
                    run('security','delete-keychain',kc)

    def sign(self, keychain, target):
        # The SHA-1 fingerprint here is the identifier accepted by codesign.
        run('codesign','--force','--timestamp=none','--keychain',keychain,
            '--sign', self.cert.fingerprint(hashes.SHA1()).hex().upper(),target)

    def tool(self, sdk, *args):
        # Sparkle accepts a base64 seed on stdin. Never use a CLI secret or log it.
        encoded = base64.b64encode(self.update.private_bytes_raw()) + b'\n'
        cmd = [sdk/'bin/sign_update','--ed-key-file','-',*args]
        result = subprocess.run(cmd, input=encoded, capture_output=True)
        require(result.returncode == 0, 'Sparkle signature operation failed')
        return result.stdout.decode().strip()

    def write_feed(self, sdk, bundle, release, build, url, archive, feed):
        signature = self.tool(sdk,'-p',archive)
        self.tool(sdk,'--verify',archive,signature)
        self.update.public_key().verify(base64.b64decode(signature,validate=True),archive.read_bytes())
        rss = ET.Element('rss',version='2.0')
        channel = ET.SubElement(rss,'channel')
        ET.SubElement(channel,'title').text = 'Linkrocket'
        ET.SubElement(channel, f'{{{SPARKLE}}}bundleIdentifier').text = bundle
        item = ET.SubElement(channel,'item')
        ET.SubElement(item,'title').text = 'Linkrocket '+release
        for name, value in [('version',build),('shortVersionString',release),('minimumSystemVersion','14.0')]:
            ET.SubElement(item,f'{{{SPARKLE}}}'+name).text=value
        ET.SubElement(item,'enclosure',{'url':url,'length':str(archive.stat().st_size),
            'type':'application/octet-stream', f'{{{SPARKLE}}}edSignature':signature})
        ET.ElementTree(rss).write(feed,encoding='utf-8',xml_declaration=True)
        self.tool(sdk,feed)
        self.tool(sdk,'--verify',feed)


def setup_info(plist, url, public):
    plist.update(SUFeedURL=url, SUPublicEDKey=public,
        SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False, SUAllowsAutomaticUpdates=False,
        SUEnableSystemProfiling=False, SUEnableJavaScript=False, SUVerifyUpdateBeforeExtraction=True,
        SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True, SUAllowsKeyRotationBeforeExtraction=False)


def compile_host(sdk, cpu, src, dst):
    run('xcrun','clang','-O2','-arch',cpu,'-mmacosx-version-min=14.0','-fblocks','-fno-objc-arc',
        '-DLINKROCKET_SPARKLE','-F',sdk,src,'-o',dst,'-Wl,-rpath,@executable_path/../Frameworks',
        '-framework','Sparkle','-framework','Cocoa','-framework','WebKit','-framework','Security',
        '-framework','SystemConfiguration')


def bundle_framework(identity,kc,sdk,app):
    fw = app/'Contents/Frameworks/Sparkle.framework'
    run('ditto',sdk/'Sparkle.framework',fw)
    root = fw/'Versions/B'
    require((root/'Autoupdate').is_file() and (root/'Updater.app').is_dir(), 'Incomplete Sparkle distribution')
    for path in [*sorted((root/'XPCServices').glob('*.xpc')),root/'Autoupdate',root/'Updater.app',fw]:
        identity.sign(kc,path)


def archive_app(identity,kc,app,archive):
    identity.sign(kc,app)
    run('codesign','--verify','--deep','--strict',app)
    run('ditto','-c','-k','--keepParent','--norsrc',app,archive)
