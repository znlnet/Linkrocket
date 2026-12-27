"""Finalize verified staging archives on macOS. Never publish trial output."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import secrets
import shutil
import subprocess
import tempfile

from signing import (BASE, BUNDLE, HERE, Identity, archive_app, bundle_framework,
                     compile_host, release_seed, require, run, setup_info)
from version import VERSION, BUILD

NESTED = ('Frameworks/hiddify-core.dylib', 'Helpers/controller', 'Helpers/parser', 'Helpers/xray')
TRUST = 'linkrocket-trust.json'


def check_identity(identity, previous_tag, previous_file):
    if previous_tag == 'linkrocket-v0.2.7' and VERSION == '0.2.8':
        require(not previous_file.exists(), 'Unexpected initial trust record')
        return
    require(previous_tag.startswith('linkrocket-v'), 'Unexpected previous release')
    old = previous_tag.removeprefix('linkrocket-v')
    require(tuple(map(int, VERSION.split('.'))) > tuple(map(int, old.split('.'))),
            'Release version must increase')
    identity.check_previous(json.loads(previous_file.read_text()))


def unpack(archive, dest, cpu):
    run('ditto', '-x', '-k', archive, dest)
    app = dest/'Linkrocket.app'
    run('codesign', '--verify', '--strict', '--deep', app)
    contents = app/'Contents'
    for path in ('MacOS/Linkrocket', *NESTED):
        arch = subprocess.check_output(['lipo', '-archs', contents/path], text=True).strip()
        require(arch == cpu, 'CPU mismatch in '+path)
    info = plistlib.loads((contents/'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == BUNDLE and info['CFBundleVersion'] == BUILD
            and info['CFBundleShortVersionString'] == VERSION, 'Unexpected bundle or version')
    return app, info


def finalize(identity, kc, sdk, base, out, cpu):
    name = f'Linkrocket-{VERSION}-macOS-{cpu}.zip'
    feed = f'appcast-{cpu}.xml'
    archive = out/name
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        app, info = unpack(base/name, root/'input', cpu)
        contents = app/'Contents'
        setup_info(info, f'{BASE}/latest/download/{feed}', identity.public)
        (contents/'Info.plist').write_bytes(plistlib.dumps(info))
        compile_host(sdk, cpu, HERE/'Linkrocket.m', root/'host')
        os.replace(root/'host', contents/'MacOS/Linkrocket')
        for path in NESTED:
            identity.sign(kc, contents/path)
        bundle_framework(identity, kc, sdk, app)
        license_file = next((f for f in sdk.glob('LICENSE*') if f.is_file()), None)
        require(license_file is not None, 'Sparkle license missing')
        shutil.copyfile(license_file, contents/'Resources/licenses/Sparkle.txt')
        archive_app(identity, kc, app, archive)
        require(0 < archive.stat().st_size <= 180 << 20, 'Archive exceeds updater limit')
        checked, installed = unpack(archive, root/'output', cpu)
        require(info == installed, 'Installed update settings differ')
        fw = checked/'Contents/Frameworks/Sparkle.framework'
        require((fw/'Versions/Current').is_symlink() and (fw/'Sparkle').is_file(),
                'Framework symlinks were lost')
        prefix = str(root/'cert')
        run('codesign', '-d', '--extract-certificates='+prefix, checked)
        require(hashlib.sha256((root/'cert0').read_bytes()).hexdigest() == identity.trust['certificateSHA256'],
                'Unexpected signing certificate')
        identity.write_feed(sdk, BUNDLE, VERSION, BUILD,
                            f'{BASE}/download/linkrocket-v{VERSION}/{name}', archive, out/feed)
        print('Verified signed package and feed for', cpu, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ('sdk', 'base', 'out', 'previous'):
        parser.add_argument('--'+flag, type=Path, required=True)
    parser.add_argument('--trial', action='store_true')
    args = parser.parse_args()
    if args.trial:
        require(not os.environ.pop('LINKROCKET_RELEASE_SEED', ''), 'Unexpected secret for trial')
        identity = Identity(secrets.token_bytes(32))
    else:
        identity = Identity(release_seed())
        check_identity(identity, (args.previous/'tag').read_text().strip(), args.previous/TRUST)
    args.out.mkdir()
    with identity.keychain() as kc:
        for cpu in ('arm64', 'x86_64'):
            finalize(identity, kc, args.sdk.resolve(), args.base, args.out, cpu)
    (args.out/TRUST).write_text(json.dumps(identity.trust, sort_keys=True, indent=2)+'\n')
    if args.trial:
        shutil.rmtree(args.out)
        print('Trial packages verified and discarded. Nothing to publish.')


if __name__ == '__main__':
    main()
