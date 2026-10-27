"""Validate an SDK source archive before extracting any regular files."""
import argparse
import hashlib
import json
import tarfile
from pathlib import Path, PurePosixPath

parser = argparse.ArgumentParser()
parser.add_argument('--archive', type=Path, required=True)
parser.add_argument('--destination', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
assert not args.destination.exists(), 'Use a new extraction destination'
with tarfile.open(args.archive, 'r:gz') as archive:
    members = archive.getmembers()
    assert len(members) <= 5000
    names = [m.name for m in members]
    assert len(names) == len(set(names))
    for member in members:
        p = PurePosixPath(member.name)
        assert member.isfile() and not p.is_absolute() and '..' not in p.parts and p.as_posix() == member.name
        assert len(p.parts) > 1 and p.parts[0] == 'ont-sdk'
        assert not {'.git', '.tools', '.build', '.swiftpm', '__pycache__', 'DerivedData'} & set(p.parts)
        assert member.size <= 64 * 1024 * 1024 and member.mode in [0o644, 0o755]
        assert not p.name.endswith(('.p12', '.pfx', '.mobileprovision', '.xcuserstate', '.pyc'))
        assert p.name not in {'wallet.dat', '.DS_Store'}
    assert sum(m.size for m in members) <= 1024 * 1024 * 1024
    manifest_member = archive.getmember('ont-sdk/SOURCE-MANIFEST.json')
    assert manifest_member.size <= 4 * 1024 * 1024
    manifest = json.load(archive.extractfile(manifest_member))
    assert manifest['schemaVersion'] == 1
    for path in manifest['files']:
        p = PurePosixPath(path)
        assert not p.is_absolute() and '..' not in p.parts and p.as_posix() == path
    expected = {'ont-sdk/' + p for p in manifest['files']} | {'ont-sdk/SOURCE-MANIFEST.json'}
    assert set(names) == expected
    required = {'Package.swift', 'Package.resolved', 'LICENSE', 'COPYING-GPL-3.0.txt', 'NOTICE.md',
        'ThirdParty/MATERIALS.json', 'Sources/OntCrypto/Wordlist/english.txt'}
    required |= {f'Packages/{p}/{f}' for p in ['ont-crypto-extra', 'ont-layer2'] for f in ['Package.swift', 'Package.resolved']}
    assert required <= manifest['files'].keys()
    for member in members:
        if member is manifest_member:
            continue
        row = manifest['files'][member.name.removeprefix('ont-sdk/')]
        assert (member.mode, member.size) == (row['mode'], row['bytes'])
        assert hashlib.file_digest(archive.extractfile(member), 'sha256').hexdigest() == row['sha256'], member.name
    args.destination.mkdir(parents=True)
    archive.extractall(args.destination, filter='data')
for p, row in manifest['files'].items():
    file = args.destination / 'ont-sdk' / p
    assert file.is_file() and not file.is_symlink()
    assert hashlib.sha256(file.read_bytes()).hexdigest() == row['sha256']
    assert file.stat().st_mode & 0o777 == row['mode']
result = {'scope': 'source snapshot integrity and safe extraction, not a published release',
    'archive': str(args.archive.resolve()), 'archiveSHA256': hashlib.sha256(args.archive.read_bytes()).hexdigest(),
    'extractedRoot': str((args.destination / 'ont-sdk').resolve()), 'fileCount': len(manifest['files']),
    'gitBaseRevision': manifest['gitBaseRevision']}
args.output.write_text(json.dumps(result, indent=2) + '\n')
print(f'Archive verified and extracted: {result["fileCount"]} exact files with modes')
