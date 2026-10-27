"""Create a reproducible archive of indexed files from the current worktree."""
import argparse
import gzip
import hashlib
import io
import json
import stat
import subprocess
import tarfile
from pathlib import Path, PurePosixPath

parser = argparse.ArgumentParser()
parser.add_argument('--output', required=True, type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
paths = subprocess.check_output(['git', 'ls-files', '-z'], cwd=root).decode().split('\0')
paths = sorted(p for p in paths if p)
assert len(paths) == len(set(paths))
for p in paths:
    parts = PurePosixPath(p).parts
    assert not PurePosixPath(p).is_absolute() and '..' not in parts
    assert not {'.git', '.tools', '.build', '.swiftpm', '__pycache__', 'DerivedData'} & set(parts), p
    assert not p.endswith(('.p12', '.pfx', '.mobileprovision', '.xcuserstate', '.pyc')), p
    assert PurePosixPath(p).name not in {'wallet.dat', '.DS_Store', 'SOURCE-MANIFEST.json'}, p
    assert (root / p).is_file() and not (root / p).is_symlink(), p
required = ['Package.swift', 'Package.resolved', 'LICENSE', 'COPYING-GPL-3.0.txt', 'NOTICE.md',
    'ThirdParty/MATERIALS.json', 'Sources/OntCrypto/Wordlist/english.txt', 'docs/DISTRIBUTION.md']
required += [f'Packages/{p}/{f}' for p in ['ont-crypto-extra', 'ont-layer2'] for f in ['Package.swift', 'Package.resolved']]
assert set(required) <= set(paths), 'Index new distribution files before archiving'
assert not args.output.exists(), 'Choose a new output path; do not overwrite an artifact'
assert args.output.resolve() not in {(root / p).resolve() for p in paths}
revision = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
files = {}
args.output.parent.mkdir(parents=True, exist_ok=True)
with args.output.open('wb') as output, gzip.GzipFile(filename='', fileobj=output, mode='wb', mtime=0) as compressed:
    with tarfile.open(fileobj=compressed, mode='w|', format=tarfile.PAX_FORMAT) as archive:
        def add(name, data, mode):
            entry = tarfile.TarInfo('ont-sdk/' + name)
            entry.size, entry.mode, entry.mtime = len(data), mode, 0
            archive.addfile(entry, io.BytesIO(data))
        for path in paths:
            file = root / path
            data = file.read_bytes()
            mode = stat.S_IMODE(file.stat().st_mode)
            mode = 0o755 if mode & 0o111 else 0o644
            files[path] = {'sha256': hashlib.sha256(data).hexdigest(), 'mode': mode, 'bytes': len(data)}
            add(path, data, mode)
        manifest = {'schemaVersion': 1, 'gitBaseRevision': revision,
            'snapshot': 'indexed paths with current worktree content; per-file hashes are authoritative, not a release tag',
            'files': files}
        add('SOURCE-MANIFEST.json', (json.dumps(manifest, sort_keys=True, indent=2) + '\n').encode(), 0o644)
for path, row in files.items():
    assert hashlib.sha256((root / path).read_bytes()).hexdigest() == row['sha256'], f'Source changed during archive: {path}'
print(f'Archived {len(files)} files in ont-sdk/; caches, Git metadata, SDK dependency binaries and user wallets excluded')
