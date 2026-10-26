"""Read-only gate: verify the reference checkout and fixture provenance."""
import hashlib
import json
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parent.parent
source = root.parent / 'ontology-go-sdk'
baseline = json.loads((root / 'docs/baseline.json').read_text())['goSDK']
revision = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
dirty = subprocess.check_output(['git', '-C', str(source), 'status', '--porcelain', '--untracked-files=no'], text=True).strip()
if dirty:
    raise SystemExit('Go SDK tracked files are modified; baseline is not reproducible')
if revision != baseline['revision']:
    raise SystemExit('Go SDK revision differs from pinned baseline')
for name, field in [('go.mod', 'goModSHA256'), ('go.sum', 'goSumSHA256')]:
    if hashlib.sha256((source / name).read_bytes()).hexdigest() != baseline[field]:
        raise SystemExit(f'{name} differs from pinned baseline')
for path in [root/'Tests/OntMigrationTests/Fixtures/core.json', root/'Tests/OntMigrationTests/Fixtures/compatibility.json', root/'Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/compatibility.json']:
    if json.loads(path.read_text())['goSDKRevision'] != revision:
        raise SystemExit(f'Fixture revision mismatch: {path}')
print('Pinned Go checkout and fixture provenance verified')
