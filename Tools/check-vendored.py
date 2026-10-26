"""Check the unmodified, release-pinned Bitcoin Core hash primitive subset."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parent.parent
baseline = json.loads((root / 'docs/baseline.json').read_text())['vendoredDependencies']
for dependency in baseline:
    directory = root / dependency['path']
    metadata = json.loads((directory / 'UPSTREAM.json').read_text())
    for field in ['repository', 'version', 'revision', 'license']:
        assert metadata[field] == dependency[field], f'Vendor baseline mismatch: {field}'
    assert set(metadata['files']) == set(dependency['files']), 'Vendor file inventory changed'
    actual = {str(p.relative_to(directory)) for p in directory.rglob('*') if p.is_file()}
    assert actual == set(metadata['files']) | {'UPSTREAM.json'}, 'Unexpected vendored file'
    for name, expected in dependency['files'].items():
        assert metadata['files'][name] == expected, f'Vendor metadata mismatch: {name}'
        assert hashlib.sha256((directory / name).read_bytes()).hexdigest() == expected, f'Vendor source changed: {name}'
print('Release-pinned Bitcoin Core RIPEMD160 sources and MIT license verified')
