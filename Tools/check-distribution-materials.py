"""Verify copied source materials; no claim of downstream application approval."""
import argparse
import hashlib
import json
import plistlib
import re
import zipfile
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--upstreams', action='store_true')
parser.add_argument('--openssl-zip', type=Path)
parser.add_argument('--output', type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
digest = lambda data: hashlib.sha256(data).hexdigest()
read = lambda path: json.loads((root / path).read_text())
materials = read('ThirdParty/MATERIALS.json')
baseline = read('docs/baseline.json')
pins = {p['identity']: p for p in read('Packages/ont-crypto-extra/Package.resolved')['pins']}
assert materials['schemaVersion'] == 1 and len(materials['materials']) == 16
assert len({r['path'] for r in materials['materials']}) == 16
expected_components = {'bigint', 'cryptoswift', 'swift-secp256k1', 'openssl-package',
    'swift-secp256k1-vendor', 'openssl-upstream', 'ontology-go-sdk', 'ontology',
    'ontology-crypto', 'gnu-gpl-v3', 'bitcoin-ripemd160', 'bip39-wordlist', 'iavl-verifier'}
assert {r['component'] for r in materials['materials']} == expected_components
for row in materials['materials']:
    path = Path(row['path'])
    assert not path.is_absolute() and '..' not in path.parts
    data = (root / path).read_bytes()
    assert data and digest(data) == row['sha256'], f'Material changed: {path}'
    if row['component'] in pins:
        pin = pins[row['component']]
        assert (row['upstream']['version'], row['upstream']['revision']) == (
            pin['state']['version'], pin['state']['revision'])
        assert row['upstream']['repository'] == pin['location']
    if row['component'] == 'swift-secp256k1-vendor':
        assert row['upstream']['revision'] == pins['swift-secp256k1']['state']['revision']
    if args.upstreams:
        upstream = (root / row['upstreamLocalPath']).read_bytes()
        if row.get('upstreamExtraction') == 'leading-block-comment':
            assert upstream.startswith(b'/*')
            upstream = upstream.split(b'*/', 1)[0] + b'*/\n'
        assert upstream == data, f'Upstream material mismatch: {path}'
third_party_files = {str(p.relative_to(root)) for p in (root / 'ThirdParty').rglob('*') if p.is_file()}
assert third_party_files == {'ThirdParty/MATERIALS.json'} | {
    r['path'] for r in materials['materials'] if r['path'].startswith('ThirdParty/')}
assert (root / 'LICENSE').read_bytes() == (root / 'ThirdParty/ontology-LICENSE').read_bytes()
assert b'GNU GENERAL PUBLIC LICENSE' in (root / 'COPYING-GPL-3.0.txt').read_bytes()
assert materials['acknowledgment'] in (root / 'NOTICE.md').read_text()

binary = materials['binaryDependency']
assert binary['version'] == baseline['additionalDependency']['version'] == pins['openssl-package']['state']['version']
assert binary['revision'] == baseline['additionalDependency']['revision'] == pins['openssl-package']['state']['revision']
assert binary['sha256'] == baseline['additionalDependency']['artifactSHA256']
assert binary['url'] == 'https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip'
result = {'scope': 'source materials, pinned provenance and optional upstream binary metadata; not final release acceptance',
    'materialCount': 16, 'upstreamCopiesCompared': args.upstreams, 'openssl': None}
if args.openssl_zip:
    with args.openssl_zip.open('rb') as stream:
        assert hashlib.file_digest(stream, 'sha256').hexdigest() == binary['sha256']
    slices = []
    with zipfile.ZipFile(args.openssl_zip) as archive:
        info = plistlib.loads(archive.read('OpenSSL.xcframework/Info.plist'))
        for lib in info['AvailableLibraries']:
            if lib['SupportedPlatform'] != 'ios' or lib.get('SupportedPlatformVariant') not in [None, 'simulator']:
                continue
            prefix = 'OpenSSL.xcframework/' + lib['LibraryIdentifier'] + '/' + lib['LibraryPath'] + '/'
            details = plistlib.loads(archive.read(prefix + 'Info.plist'))
            assert details['CFBundleShortVersionString'] == binary['version']
            assert tuple(map(int, details['MinimumOSVersion'].split('.'))) <= (16, 0)
            header = archive.read(prefix + 'Headers/opensslv.h')
            version = re.search(rb'#\s*define OPENSSL_VERSION_STR "([^"]+)"', header).group(1).decode()
            assert version == binary['upstreamHeaderVersion'] == '3.6.5'
            privacy = archive.read(prefix + 'PrivacyInfo.xcprivacy')
            assert isinstance(plistlib.loads(privacy), dict)
            slices.append({'identifier': lib['LibraryIdentifier'], 'architectures': lib['SupportedArchitectures'],
                'declaredMinimumOS': details['MinimumOSVersion'], 'headerVersion': version,
                'headerSHA256': digest(header), 'upstreamPrivacyManifestSHA256': digest(privacy)})
    assert {s['identifier'] for s in slices} == {'ios-arm64', 'ios-arm64_x86_64-simulator'}
    result['openssl'] = {'archiveSHA256': binary['sha256'], 'slices': slices,
        'boundary': 'Metadata is upstream-declared; no physical iOS16 execution or privacy behavior certification.'}
if args.output:
    args.output.write_text(json.dumps(result, indent=2) + '\n')
print('Distribution materials verified: 16 exact source texts; pinned OpenSSL metadata' if args.openssl_zip
      else 'Distribution materials verified: 16 exact source texts and dependency pins')
