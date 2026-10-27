"""Current-toolchain phase 7 audit; release and later phases stay separate."""
import argparse
import hashlib
import json
import re
import subprocess
import time
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--udid', required=True)
parser.add_argument('--gate', required=True, type=Path)
parser.add_argument('--start', action='store_true')
parser.add_argument('--output', type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent


def source_hashes():
    files = set()
    folders = ['Sources', 'Tests/OntMigrationTests', 'Tools',
               'Packages/ont-crypto-extra/Sources', 'Packages/ont-crypto-extra/Tests',
               'Packages/ont-layer2/Sources', 'Packages/ont-layer2/Tests']
    for folder in folders:
        files.update(p for p in (root / folder).rglob('*') if p.is_file() and '__pycache__' not in p.parts)
    names = ['Package.swift', 'Package.resolved', '.github/workflows/ci.yml',
             'Packages/ont-crypto-extra/Package.swift', 'Packages/ont-crypto-extra/Package.resolved',
             'Packages/ont-layer2/Package.swift', 'Packages/ont-layer2/Package.resolved',
             'docs/go-api.json', 'docs/go-tests.json', 'docs/websocket-coverage.json',
             'docs/stage7-api-responsibilities.json', 'docs/websocket-fixture-provenance.json']
    files.update(root / name for name in names if (root / name).is_file())
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


if args.start:
    args.gate.mkdir(parents=True, exist_ok=True)
    (args.gate / 'start.json').write_text(json.dumps({'startedAt': time.time(), 'sourceSHA256': source_hashes()}, indent=2)+'\n')
    print('Recorded phase 7 gate source snapshot')
    raise SystemExit(0)

start = json.loads((args.gate / 'start.json').read_text())
assert start['sourceSHA256'] == source_hashes(), 'Sources or gate changed during validation; rerun complete gate'
entries = json.loads((root / 'docs/go-api.json').read_text())
assert len(entries) == 770 and len({(r['file'], r['name']) for r in entries}) == 770
for stage in range(1, 8):
    assert all(r['status'] == 'implemented' and r.get('swiftAPI') and r.get('test') for r in entries if r['stage'] == stage)
phase = [r for r in entries if r['stage'] == 7]
assert len(phase) == 83 and sum(r['status'] == 'implemented' for r in entries) >= 686
assert len(json.loads((root / 'docs/go-tests.json').read_text())) == 46
review = json.loads((root / 'docs/stage7-api-responsibilities.json').read_text())
assert {(r['file'], r['name']) for r in review['reviewedDeclarations']} == {(r['file'], r['name']) for r in phase}
assert len(review['publicFieldAdapters']) == 5 and review['aggregateAdapters']
prior = json.loads((args.gate / 'stage6-verified.json').read_text())
assert prior['stage'] == 6 and prior['hosted']['summary']['passedTests'] == 78
assert all(r['device']['deviceId'] == args.udid for r in prior['hosted']['summary']['devicesAndConfigurations'])
for path, digest in prior['sourceSHA256'].items():
    assert (root / path).is_file() and hashlib.sha256((root / path).read_bytes()).hexdigest() == digest, path

native = json.loads((root / '.tools/websocket-increments-verified.json').read_text())
assert (root / '.tools/websocket-increments-verified.json').stat().st_mtime >= start['startedAt']
expected = set()
for source in (root / 'Tests/OntMigrationTests').glob('WebSocket*Tests.swift'):
    expected.update(re.findall(r'func (webSocket\w+)\(', source.read_text()))
assert len(expected) == 62 and set(native['actuallyPassed']) == expected
assert len(native['foundationActuallyPassed']) == 7 and native['reportedTests'] == 62
assert not native['skippedTests']
native_run = Path(native['run'])
for name, count in [('swift-models.json', 19), ('swift-wires.json', 28), ('swift-pushes.json', 25)]:
    path = native_run / name
    assert path.stat().st_mtime >= start['startedAt']
    data = json.loads(path.read_text())
    assert len(data['responses'] if name == 'swift-models.json' else data) == count
for name, count in [('websocket', 28), ('websocket-push', 25)]:
    fixture = json.loads((root / 'Tests/OntMigrationTests/Fixtures' / (name+'.json')).read_text())
    assert fixture['goSDKRevision'] == '7be3a87f67896f1f18a0c404107896d244d00f4a'
    assert len(fixture['wires'] if name == 'websocket' else fixture['records']) == count

hosted = json.loads((root / '.tools/keychain-host-verified.json').read_text())
assert (root / '.tools/keychain-host-verified.json').stat().st_mtime >= start['startedAt']
result = Path(hosted['resultBundle'])
assert result.is_dir() and result.stat().st_mtime >= start['startedAt']
# Re-read actual xcresult/entitlements rather than trusting a saved summary alone.
subprocess.run(['python3', str(root/'Tools/check-keychain-result.py'), '--stage4', '--stage5', '--stage6', '--stage7',
                '--result', str(result), '--host', str(root/'.tools/KeychainHostDerivedData/Build/Products/Debug-iphonesimulator/KeychainHost.app'),
                '--output', str(args.gate/'host-rechecked.json'), '--udid', args.udid], check=True)
actual = json.loads((args.gate/'host-rechecked.json').read_text())
assert actual['summary']['passedTests'] == 140 and len(actual['requiredTests']) == 140
assert all(actual['requiredTests'].get(name+'()') == 'Passed' for name in expected)
for name in ['stages0-6.log', 'websocket.log', 'hosted.log']:
    log = (args.gate / name).read_text()
    assert not re.search(r'/ontology-swift/(?:Sources|Tests|Tools/KeychainHost|Packages/ont-crypto-extra/(?:Sources|Tests))/[^\n]*\.swift:\d+(?::\d+)?: warning:', log), name
sdk = root.parent/'ontology-go-sdk'
assert subprocess.check_output(['git','-C',str(sdk),'rev-parse','HEAD'],text=True).strip() == '7be3a87f67896f1f18a0c404107896d244d00f4a'
assert not subprocess.check_output(['git','-C',str(sdk),'status','--porcelain'],text=True).strip()
record = {
    'stage': 7, 'status': 'current-toolchain local acceptance passed; final release environments pending',
    'goSDKRevision': '7be3a87f67896f1f18a0c404107896d244d00f4a',
    'toolchain': {'swift': subprocess.check_output(['xcrun','swift','--version'],text=True).strip(), 'xcode': subprocess.check_output(['xcodebuild','-version'],text=True).strip()},
    'declarations': {'phase7':83,'mappedTotal':sum(r['status']=='implemented' for r in entries),'all':770,'originalGoTests':46},
    'gate':str(args.gate.resolve()), 'priorPhase6':prior, 'nativeWebSocket':native, 'hosted':actual,
    'sourceSHA256':source_hashes(),
    'notVerified':['Swift 6.1 paired environment','actual iOS 16 runtime','physical device','actual node, assets and consensus','remote CI'],
    'remaining':['phase 8 credentials retains original full scope','phase 9 Layer2 and final release retain original full scope'],
}
assert args.output is not None
args.output.write_text(json.dumps(record,indent=2)+'\n')
print('Stage 7 accepted locally: 83/83 declarations, complete stages 0-6, 62 native WS tests, 140 hosted iOS tests; release and phases 8-9 remain pending')
