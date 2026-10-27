"""Phase 8 source, fixture, fresh-output and actual hosted-result acceptance."""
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
revision = '7be3a87f67896f1f18a0c404107896d244d00f4a'


def source_hashes():
    files = set()
    for folder in ['Sources', 'Tests/OntMigrationTests', 'Tools',
                   'Packages/ont-crypto-extra/Sources', 'Packages/ont-crypto-extra/Tests',
                   'Packages/ont-layer2/Sources', 'Packages/ont-layer2/Tests']:
        files.update(p for p in (root/folder).rglob('*') if p.is_file() and '__pycache__' not in p.parts)
    files.update((root/'docs').glob('*-coverage.json'))
    files.update(root/p for p in ['Package.swift', 'Package.resolved', '.github/workflows/ci.yml',
        'Packages/ont-crypto-extra/Package.swift', 'Packages/ont-crypto-extra/Package.resolved',
        'Packages/ont-layer2/Package.swift', 'Packages/ont-layer2/Package.resolved',
        'docs/go-api.json', 'docs/go-tests.json', 'docs/stage8-api-responsibilities.json',
        'docs/credential-fixture-provenance.json'])
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(files)}


def json_file(path):
    return json.loads(path.read_text())


def test_names(paths):
    names = set()
    for path in paths:
        names.update(re.findall(r'@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(', path.read_text(), re.S))
    return names


if args.start:
    # Reject wrong target before running gates or overwriting stable evidence.
    devices = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j'],text=True))
    matches = [d for runtime,items in devices['devices'].items() if '.iOS-' in runtime
               for d in items if d['isAvailable'] and d['udid'] == args.udid]
    assert len(matches) == 1, 'Provide exactly one available iOS Simulator UDID'
    args.gate.mkdir(parents=True, exist_ok=True)
    (args.gate/'start.json').write_text(json.dumps({'startedAt':time.time(),'sourceSHA256':source_hashes()},indent=2)+'\n')
    print('Recorded phase 8 source snapshot and validated simulator target')
    raise SystemExit(0)

start = json_file(args.gate/'start.json')
assert start['sourceSHA256'] == source_hashes(), 'Source/gate changed during validation; rerun full gate'
entries = json_file(root/'docs/go-api.json')
assert len(entries) == 770 and len({(r['file'],r['name']) for r in entries}) == 770
for stage in range(1,9):
    assert all(r['status'] == 'implemented' and r.get('swiftAPI') and r.get('test') for r in entries if r['stage'] == stage)
phase = [r for r in entries if r['stage'] == 8]
assert len(phase) == 63 and sum(r['status']=='implemented' for r in entries) >= 749
assert len(json_file(root/'docs/go-tests.json')) == 46
review = json_file(root/'docs/stage8-api-responsibilities.json')
assert {(r['file'],r['name']) for r in review['reviewedDeclarations']} == {(r['file'],r['name']) for r in phase}
expected_fields = set()
for file in ['cred.go','cred_jwt.go']:
    text = (root.parent/'ontology-go-sdk'/file).read_text()
    for model, body in re.findall(r'type (\w+) struct \{(.*?)\n\}', text, re.S):
        for field in re.findall(r'^\s*([A-Z]\w*)\s+', body, re.M):
            expected_fields.add((file,model,field))
assert len(expected_fields) == 62
assert {(r['file'],r['goType'],r['goField']) for r in review['publicFields']} == expected_fields
for field in review['publicFields']:
    assert 'public let '+field['swiftProperty']+':' in (root/field['source']).read_text()
assert len(review['originalGoScenarios']) == 3 and len(review['aggregateAdapters']) == 3
all_tests = test_names(list((root/'Tests/OntMigrationTests').glob('*.swift')) + list((root/'Packages/ont-crypto-extra/Tests/OntCryptoExtraTests').glob('*.swift')))
for item in review['reviewedDeclarations']:
    assert all(name.strip() in all_tests for name in item['test'].split(';')), item
for item in review['originalGoScenarios']:
    assert all(name in all_tests for name in item['offlineCoverage']), item
provenance = json_file(root/'docs/credential-fixture-provenance.json')
assert provenance['goSDKRevision'] == revision and len(provenance['fixtures']) == 7
for info in provenance['fixtures'].values():
    assert (root/info['fixture']).is_file() and (root/info['oracle']).is_file()
prior = json_file(args.gate/'stage7-verified.json')
assert prior['stage'] == 7 and prior['hosted']['summary']['passedTests'] == 140
for path, digest in prior['sourceSHA256'].items():
    assert hashlib.sha256((root/path).read_bytes()).hexdigest() == digest, path

increments = {}
increment_sources = {
    'codecs': ['CredentialModelTests', 'CredentialJWTTests'],
    'time': ['CredentialTimeTests'], 'conversion': ['CredentialConversionTests'],
    'keys': ['CredentialKeyTests'], 'signing': ['CredentialServiceTests'],
    'records': ['CredentialRecordTests']}
expected_counts = {'codecs':8,'time':2,'conversion':4,'keys':5,'signing':8,'records':5}
# A fresh gate log must contain its terminal marker, tests must actually pass,
# and newly written output files must be located in that independent run folder.
markers = {'codecs':'Credential codec increment verified', 'time':'Credential time increment verified',
            'conversion':'Credential conversion increment verified', 'keys':'Credential key increment verified',
            'signing':'Credential signing increment verified', 'records':'Credential record increment verified'}
for name, marker in markers.items():
    log_path = args.gate/(name+'.log')
    log = log_path.read_text()
    assert log_path.stat().st_mtime >= start['startedAt'] and marker in log, name
    assert not re.search(r'Test .* failed|Test .* skipped|with 0 tests',log), name
    assert not re.search(r'/ontology-swift/(?:Sources|Tests|Packages/ont-crypto-extra/(?:Sources|Tests))/[^\n]*\.swift:\d+(?::\d+)?: warning:',log), name
    sources = [root/'Tests/OntMigrationTests'/(file+'.swift') for file in increment_sources[name]]
    if name in ['keys','signing','records']:
        sources += [root/'Packages/ont-crypto-extra/Tests/OntCryptoExtraTests'/(file+'.swift') for file in increment_sources[name]]
    expected_increment = test_names(sources)
    passed = set(re.findall(r'Test (\w+)\(\) passed after',log))
    assert len(expected_increment) == expected_counts[name] and passed == expected_increment, (name, passed, expected_increment)
    match = re.search(re.escape(marker)+r'; fresh results: (.+)',log)
    assert match, name
    run = Path(match[1])
    outputs = list(run.glob('swift-*.json'))
    assert outputs and all(p.stat().st_mtime >= start['startedAt'] for p in outputs), name
    increments[name] = {'run':str(run),'logSHA256':hashlib.sha256(log_path.read_bytes()).hexdigest(),
                        'outputs':{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in outputs}}
# Re-read xcresult and signed host entitlements rather than accepting saved summaries.
hosted = json_file(root/'.tools/keychain-host-verified.json')
result = Path(hosted['resultBundle'])
assert result.is_dir() and result.stat().st_mtime >= start['startedAt']
subprocess.run(['python3',str(root/'Tools/check-keychain-result.py'), '--stage4','--stage5','--stage6','--stage7','--stage8',
    '--result',str(result),'--host',str(root/'.tools/KeychainHostDerivedData/Build/Products/Debug-iphonesimulator/KeychainHost.app'),
    '--output',str(args.gate/'host-rechecked.json'),'--udid',args.udid],check=True)
actual = json_file(args.gate/'host-rechecked.json')
expected = test_names((root/'Tests/OntMigrationTests').glob('Credential*Tests.swift'))
assert len(expected) == 28 and actual['summary']['passedTests'] == 168 and len(actual['requiredTests']) == 168
assert all(actual['requiredTests'].get(name+'()') == 'Passed' for name in expected)
for name in ['stages0-7.log','hosted.log']:
    assert not re.search(r'/ontology-swift/(?:Sources|Tests|Tools/KeychainHost|Packages/ont-crypto-extra/(?:Sources|Tests))/[^\n]*\.swift:\d+(?::\d+)?: warning:',(args.gate/name).read_text()),name
sdk = root.parent/'ontology-go-sdk'
assert subprocess.check_output(['git','-C',str(sdk),'rev-parse','HEAD'],text=True).strip() == revision
assert not subprocess.check_output(['git','-C',str(sdk),'status','--porcelain'],text=True).strip()
record = {'stage':8,'status':'current-toolchain local acceptance passed; final release environments pending',
          'goSDKRevision':revision,'declarations':{'phase8':63,'mappedTotal':sum(r['status']=='implemented' for r in entries),'all':770,'originalGoTests':46,'publicModelFields':62},
          'toolchain':{'swift':subprocess.check_output(['xcrun','swift','--version'],text=True).strip(),'xcode':subprocess.check_output(['xcodebuild','-version'],text=True).strip()},
          'gate':str(args.gate.resolve()),'priorPhase7':prior,'credentialIncrements':increments,'hosted':actual,'sourceSHA256':source_hashes(),
          'notVerified':['Swift 6.1 paired environment','actual iOS 16 runtime','physical device','actual node, assets, deployed credential contract and consensus','remote CI'],
          'remaining':['phase 9 Layer2 and final release retain original full scope']}
assert args.output is not None
args.output.write_text(json.dumps(record,indent=2)+'\n')
print('Phase 8 locally accepted: 63 declarations, 62 fields, all six credential gates, complete stages 0-7, 168 actual hosted tests. Phase 9 and release remain pending.')
