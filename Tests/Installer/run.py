#!/usr/bin/env python3
"""Real universal DMG staging + atomic replacement with disposable apps only."""
from pathlib import Path
import hashlib
import plistlib
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / '.build' / 'qa' / 'installer'
WORK.mkdir(parents=True, exist_ok=True)


def run(*args, **kwargs):
    subprocess.run(args, check=True, timeout=120, **kwargs)


def bundle(base, binary, revision):
    dest = base / 'CiFi.app'
    tree = dest / 'Contents'
    (tree / 'MacOS').mkdir(parents=True)
    (tree / 'Resources').mkdir()
    shutil.copy2(binary, tree / 'MacOS/CiFi')
    (tree / 'Resources/test.txt').write_text('test')
    info = dict(CFBundleIdentifier='com.duoduocat.cifi', CFBundlePackageType='APPL',
                CFBundleExecutable='CiFi', LSMinimumSystemVersion='14.0',
                CFBundleShortVersionString='0.1.0', CFBundleVersion=str(revision),
                CiFiReleaseVersion=f'0.1.0-beta.{revision}', CiFiUpdateHealthProtocol=1)
    (tree / 'Info.plist').write_bytes(plistlib.dumps(info))
    sign(dest)
    return dest


def sign(app):
    run('/usr/bin/codesign', '--force', '--sign', '-', '--timestamp=none', app,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def files(app):
    return {p.relative_to(app): hashlib.sha256(p.read_bytes()).digest()
            for p in app.rglob('*') if p.is_file()}


with tempfile.TemporaryDirectory(dir=WORK, prefix="cifi-sandbox-") as folder:
    root = Path(folder)
    binaries = []
    for arch in ['arm64', 'x86_64']:
        binary = root / arch
        run('xcrun', 'swiftc', '-swift-version', '5', '-target', arch+'-apple-macosx14.0',
            '-module-cache-path', ROOT / '.build/swift-cache', '-parse-as-library',
            '-D', 'INSTALLER_TESTS', ROOT / 'Sources/Updates/UpdateHealth.swift',
            ROOT / 'Sources/Updates/UpdateInstaller.swift', Path(__file__).with_name('Fixture.swift'),
            '-o', binary)
        binaries.append(binary)
    exe = root / 'universal'
    run('xcrun', 'lipo', '-create', *binaries, '-output', exe)
    source = root / 'source'
    candidate = bundle(source, exe, 3)

    def image():
        run('/usr/bin/hdiutil', 'create', '-quiet', '-ov', '-fs', 'HFS+', '-format', 'UDZO',
            '-volname', 'CiFi-Test', '-srcfolder', source, root / 'upgrade.dmg')

    def check(name, expected):
        sample = root / ('sample-' + name)
        target = bundle(sample, exe, 2)
        orig = files(target)
        result = sample / 'outcome'
        run(target / 'Contents/MacOS/CiFi')
        for _ in range(200):
            if result.exists() and not list(sample.glob('.cifi-*')):
                break
            time.sleep(0.1)
        assert result.exists(), (name, 'no receipt', list(sample.iterdir()))
        assert result.read_text() == expected, name
        assert files(target) == (files(candidate) if expected == 'success' else orig), name
        assert not list(sample.glob('.cifi-*')), (name, 'unclean transaction')
        print('Passed:', name, flush=True)

    image()
    check('success', 'success')
    check('silent-success', 'success')
    check('discard', 'discarded')
    check('reject-version', 'rejected')
    for case in ['launch-failure', 'mismatch', 'silent-missing', 'crash', 'tamper']:
        check(case, 'restored')

    (candidate / 'Contents/Resources/test.txt').write_text('unsigned post-build mutation')
    image()
    check('reject-signature', 'rejected')
    (candidate / 'Contents/Resources/link').symlink_to('test.txt')
    sign(candidate)
    image()
    check('reject-symlink', 'rejected')
