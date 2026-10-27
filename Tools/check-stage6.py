"""Local phase 6 closure after actual complete gates, not release acceptance."""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--udid', required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
entries = json.loads((root / 'docs/go-api.json').read_text())
assert len(entries) == 770 and len({(r['file'], r['name']) for r in entries}) == 770
phase = [r for r in entries if r['stage'] == 6]
assert len(phase) == 136 and all(r['status'] == 'implemented' and r.get('swiftAPI') and r.get('test') for r in phase)
assert sum(r['status'] == 'implemented' for r in entries) >= 603
for stage in range(1, 7):
    assert all(r['status'] == 'implemented' for r in entries if r['stage'] == stage)
assert len(json.loads((root / 'docs/go-tests.json').read_text())) == 46
review = json.loads((root / 'docs/stage5-api-responsibilities.json').read_text())
native = [r for r in review['deferredAggregateCapabilities'] if r['stage'] == 6]
assert len(native) == 4 and all(r['status'] == 'implemented' for r in native)
assert all(r['status'] == 'pending' for r in review['deferredAggregateCapabilities'] if r['stage'] in (8, 9))
hosted = json.loads((root / '.tools/keychain-host-verified.json').read_text())
assert hosted['summary']['passedTests'] == 78
assert hosted['summary']['failedTests'] == hosted['summary']['skippedTests'] == hosted['summary']['expectedFailures'] == 0
assert not hosted['summary'].get('runtimeWarnings')
assert all(r['device']['deviceId'] == args.udid for r in hosted['summary']['devicesAndConfigurations'])
assert len(hosted['requiredTests']) == 78 and all(value == 'Passed' for value in hosted['requiredTests'].values())
assert Path(hosted['resultBundle']).is_dir()
counts = {
    'ontid-queries': {'records': 243}, 'ontid-operations': {'records': 132},
    'ontid-groups': {'groupVectors': 12, 'participantVectors': 4, 'records': 144},
    'ontid-services': {'transactions': 168, 'verifications': 126, 'actualGoVerificationSamples': 3},
    'ontid-models': {'records': 66}, 'global-parameters': {'transactions': 60, 'queries': 36},
    'native-administration': {'records': 84, 'addresses': 6, 'versions': 6, 'legacyPayloadOpcodes': 9},
    'base64': {'records': 19, 'protectedKeys': 12},
}
for name, expected in counts.items():
    data = json.loads((root / 'Tests/OntMigrationTests/Fixtures' / (name + '.json')).read_text())
    assert data['goSDKRevision'] == '7be3a87f67896f1f18a0c404107896d244d00f4a'
    assert all(len(data[key]) == value for key, value in expected.items())
for name in ['ontid-queries', 'ontid-operations', 'ontid-groups', 'ontid-services', 'ontid-models', 'global-parameters', 'native-administration', 'base64']:
    assert (root / '.tools' / ('swift-' + name + '.json')).stat().st_size > 0
assert subprocess.check_output(['git', '-C', str(root.parent / 'ontology-go-sdk'), 'rev-parse', 'HEAD'], text=True).strip() == '7be3a87f67896f1f18a0c404107896d244d00f4a'
assert not subprocess.check_output(['git', '-C', str(root.parent / 'ontology-go-sdk'), 'status', '--porcelain'], text=True).strip()
files = sorted(p for folder in ['Sources', 'Tests/OntMigrationTests', 'Tools/KeychainHost', 'Packages/ont-crypto-extra/Sources', 'Packages/ont-crypto-extra/Tests'] for p in (root / folder).rglob('*') if p.is_file() and '__pycache__' not in p.parts)
record = {
    'stage': 6, 'status': 'current-toolchain local acceptance passed; final release environments pending',
    'goSDKRevision': '7be3a87f67896f1f18a0c404107896d244d00f4a',
    'toolchain': {'swift': subprocess.check_output(['swift', '--version'], text=True).strip(), 'xcode': subprocess.check_output(['xcodebuild', '-version'], text=True).strip()},
    'declarations': {'phase6': len(phase), 'mappedTotal': sum(r['status'] == 'implemented' for r in entries), 'all': len(entries), 'originalGoTests': 46},
    'fixtures': counts, 'hosted': hosted,
    'sourceSHA256': {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in files},
    'notVerified': ['Swift 6.1 paired environment', 'iOS 16 actual runtime', 'physical device', 'real node / assets / consensus', 'remote CI'],
    'outOfScope': ['phases 7-9 retain their original full scope'],
}
args.output.write_text(json.dumps(record, indent=2) + '\n')
print('Stage 6 local acceptance passed: 136/136 declarations, 603/770 mapped, complete prior gates and 78 actual hosted iOS tests; final release checks remain pending')
