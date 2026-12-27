"""Build a local Android test package after the developer has set up their SDK.
Does not install an SDK, accept an agreement, or upload any output.
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import tarfile
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version = (root / 'dependencies.properties').read_text().split('core.version=')[1].strip()
digest = 'f63b14e4ef2b88bdf893f25c42169c09074e38db03a8f26b64961406a8d22d5d'
archive = root / 'build/core-archives/android.tar.gz'
aar = root / 'android/app/libs/hiddify-core.aar'

def run(*argv):
    tool = shutil.which(argv[0])
    if not tool:
        raise SystemExit('Missing tool: ' + argv[0])
    subprocess.run([tool, *argv[1:]], cwd=root, check=True)

def prepare():
    if version != '5.9.15':
        raise SystemExit('Review the release digest before changing the core version.')
    archive.parent.mkdir(exist_ok=True, parents=True)
    if not archive.exists():
        url = f'https://github.com/hiddify/hiddify-core/releases/download/v{version}/hiddify-lib-android.tar.gz'
        tmp = archive.with_suffix('.part')
        run('curl', '-fLsS', '--retry', '3', '-o', str(tmp), url)
        tmp.replace(archive)
    with archive.open('rb') as data:
        checksum = hashlib.file_digest(data, 'sha256').hexdigest()
    if checksum != digest:
        raise SystemExit('Archive digest mismatch. Do not install this file.')
    with tarfile.open(archive) as pkg:
        matches = [p for p in pkg.getmembers() if p.isfile() and Path(p.name).name == aar.name]
        if len(matches) != 1:
            raise SystemExit('Expected a single hiddify-core.aar')
        aar.parent.mkdir(parents=True, exist_ok=True)
        partial = aar.with_suffix('.partial')
        with pkg.extractfile(matches[0]) as src, partial.open('wb') as dst:
            shutil.copyfileobj(src, dst)
        partial.replace(aar)
    print('Verified Hiddify Core', version, 'for Android')

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--prepare-core', action='store_true', help='Only verify and prepare the AAR')
    mode.add_argument('--arm64-test', action='store_true',
                      help='Build and verify an ARM64 release-mode APK with a local test key')
    args = parser.parse_args()
    if not args.prepare_core:
        sdk = Path(os.getenv('ANDROID_HOME') or os.getenv('ANDROID_SDK_ROOT') or str(Path.home()/'Android/Sdk'))
        if not (sdk / 'platforms/android-36/android.jar').is_file():
            raise SystemExit('Set ANDROID_HOME to an existing Android SDK with platform 36.')
        if not (sdk / 'ndk/28.2.13676358/source.properties').is_file():
            raise SystemExit('This build requires Android NDK 28.2.13676358.')
        os.environ['ANDROID_HOME'] = str(sdk.resolve())
        if args.arm64_test and (root / 'android/key.properties').exists():
            raise SystemExit('This test build expects a checkout without android/key.properties.')
    prepare()
    if not args.prepare_core:
        run(sys.executable, 'tool/prepare_routing.py')
        run('flutter', 'pub', 'get')
        run('dart', 'run', 'slang')
        run('dart', 'run', 'build_runner', 'build', '--delete-conflicting-outputs')
        run('flutter', 'test', 'test/linkrocket')
        out = root / 'build/app/outputs/flutter-apk'
        if args.arm64_test:
            from check_apk import verify
            os.environ['ORG_GRADLE_PROJECT_shrink'] = 'false'
            run('flutter', 'build', 'apk', '--release', '--target-platform', 'android-arm64',
                '--build-name', '0.2.3', '--build-number', '50918', '--target', 'lib/main_prod.dart')
            verify(out / 'app-release.apk')
        else:
            run('flutter', 'build', 'apk', '--debug', '--target', 'lib/main_prod.dart')
            with (out / 'app-debug.apk').open('rb') as f:
                print(hashlib.file_digest(f, 'sha256').hexdigest(), f.name)
