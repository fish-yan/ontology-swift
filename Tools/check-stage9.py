"""Stage 0-9 technical evidence; never marks final release or full goal complete."""
import argparse
import hashlib
import json
import re
import subprocess
import time
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--udid', required=True)
parser.add_argument('--gate', type=Path, required=True)
parser.add_argument('--start', action='store_true')
parser.add_argument('--output', type=Path)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
revision = '7be3a87f67896f1f18a0c404107896d244d00f4a'


def read(path):
    return json.loads(path.read_text())


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_hashes():
    paths = set()
    for folder in ['ThirdParty','Examples','Packages/ont-crypto-extra/Examples','Packages/ont-layer2/Examples','Sources','Tests/OntMigrationTests','Tools','Packages/ont-crypto-extra/Sources',
                   'Packages/ont-crypto-extra/Tests','Packages/ont-layer2/Sources',
                   'Packages/ont-layer2/Tests','Packages/ont-layer2/ThirdParty']:
        paths.update(p for p in (root/folder).rglob('*') if p.is_file() and '__pycache__' not in p.parts)
    paths.update((root/'docs').glob('*-coverage.json'))
    paths.update(root/name for name in ['Package.swift','Package.resolved','.github/workflows/ci.yml',
        'Packages/ont-crypto-extra/Package.swift','Packages/ont-crypto-extra/Package.resolved',
        'Packages/ont-layer2/Package.swift','Packages/ont-layer2/Package.resolved',
        'docs/go-api.json','docs/go-tests.json','docs/go-source-audit.json','docs/go-test-scenarios.json','docs/go-field-adapters.json','docs/stage9-api-responsibilities.json','NOTICE.md','LICENSE','COPYING-GPL-3.0.txt','README.md','docs/DISTRIBUTION.md'])
    return {str(p.relative_to(root)):digest(p) for p in sorted(paths)}


def names(paths):
    return set().union(*(set(re.findall(r'@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(',p.read_text(),re.S)) for p in paths))


if args.start:
    devices = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j'],text=True))
    matches = [d for runtime,items in devices['devices'].items() if '.iOS-' in runtime
               for d in items if d['isAvailable'] and d['udid']==args.udid]
    assert len(matches)==1, 'Provide exactly one available iOS Simulator UDID'
    args.gate.mkdir(parents=True,exist_ok=True)
    (args.gate/'start.json').write_text(json.dumps({'startedAt':time.time(),'sourceSHA256':source_hashes()},indent=2)+'\n')
    print('Recorded stage 9 source snapshot and verified available simulator')
    raise SystemExit(0)

start = read(args.gate/'start.json')
assert start['sourceSHA256']==source_hashes(), 'Sources/gates changed during execution; rerun full gate'
entries = read(root/'docs/go-api.json')
assert len(entries)==770 and len({(r['file'],r['name']) for r in entries})==770
assert all(r['status']=='implemented' and r.get('swiftAPI') and r.get('test') for r in entries)
assert len(read(root/'docs/go-tests.json'))==46
phase = [r for r in entries if r['stage']==9]
assert len(phase)==21
proof_fixture = read(root/'Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json')
assert len(proof_fixture['records'])==339
original = [r for r in proof_fixture['records'] if r['source']=='raw original ont_sdk_test.go:TestOntologySdk_VerifyLayer2StoreProof']
assert len(original)==1 and original[0]['goAccepted'] and original[0]['swiftAccepted'] and original[0]['canonical']
assert sum(r['swiftAccepted'] for r in proof_fixture['records'])==141

review = read(root/'docs/stage9-api-responsibilities.json')
assert {(r['file'],r['name']) for r in review['reviewedDeclarations']}=={(r['file'],r['name']) for r in phase}
expected_fields = set()
for file,model in [('utils/layer2header.go','Layer2Header'),('utils/layer2block.go','Layer2Block'),('common/define.go','Layer2StoreProof')]:
    text = (root.parent/'ontology-go-sdk'/file).read_text()
    body = re.search(r'type '+model+r' struct \{(.*?)\n\}',text,re.S)[1]
    expected_fields.update((file,model,field) for field in re.findall(r'^\s*([A-Z]\w*)\s+',body,re.M))
assert len(review['originalGoScenarios'])==1 and review['originalGoScenarios'][0]['name']=='TestOntologySdk_VerifyLayer2StoreProof'
assert len(expected_fields)==18 and {(r['file'],r['goType'],r['goField']) for r in review['publicFields']}==expected_fields
expected_tests = names(list((root/'Packages/ont-layer2/Tests/OntLayer2Tests').glob('*Tests.swift')))
assert len(expected_tests)==12 and len([n for n in expected_tests if n.startswith('layer2Foundation')])==3
for item in review['reviewedDeclarations']:
    assert all(name.strip() in expected_tests for name in item['test'].split(';')),item
prior = read(args.gate/'stage8-verified.json')
assert prior['stage']==8 and prior['hosted']['summary']['passedTests']==168
assert (args.gate/'stage8-verified.json').stat().st_mtime>=start['startedAt']
for path,sha in prior['sourceSHA256'].items():
    assert digest(root/path)==sha,path

native = {}
for label,count in [('proof',3),('models',6)]:
    log_path=args.gate/(label+'.log');text=log_path.read_text()
    assert log_path.stat().st_mtime>=start['startedAt']
    passed=set(re.findall(r'Test (layer2\w+)\(\) passed after',text))
    assert len(passed)==count and not re.search(r'Test .* failed|Test .* skipped|with 0 tests',text),label
    match=re.search('Layer2 '+('model' if label=='models' else 'proof')+r' increment verified; fresh results: (.+)',text)
    assert match,label
    folder=Path(match[1]);outputs=list(folder.glob('swift-*.json'))
    assert outputs and all(p.stat().st_mtime>=start['startedAt'] for p in outputs),label
    native[label]={'run':str(folder),'actuallyPassed':sorted(passed),'logSHA256':digest(log_path),'outputs':{p.name:digest(p) for p in outputs}}
loopback=read(args.gate/'native-loopback.json')
assert len(loopback['actuallyPassed'])==3 and not loopback['skippedTests']
assert (args.gate/'native-loopback.json').stat().st_mtime>=start['startedAt']
loopback_run=Path(loopback['run'])
assert (loopback_run/'swift-tests.log').stat().st_mtime>=start['startedAt']
subprocess.run(['python3',str(root/'Tools/check-layer2-loopback.py'),'--run',str(loopback_run),'--output',str(args.gate/'loopback-rechecked.json')],check=True)
assert set(native['proof']['actuallyPassed']+native['models']['actuallyPassed']+loopback['actuallyPassed'])==expected_tests

hosted=read(root/'.tools/keychain-host-verified.json')
result=Path(hosted['resultBundle'])
assert result.is_dir() and result.stat().st_mtime>=start['startedAt']
subprocess.run(['python3',str(root/'Tools/check-keychain-result.py'),'--stage4','--stage5','--stage6','--stage7','--stage8','--stage9',
    '--result',str(result),'--host',str(root/'.tools/KeychainHostDerivedData/Build/Products/Debug-iphonesimulator/KeychainHost.app'),
    '--output',str(args.gate/'host-rechecked.json'),'--udid',args.udid],check=True)
actual=read(args.gate/'host-rechecked.json')
assert actual['summary']['passedTests']==180 and len(actual['requiredTests'])==180
assert all(actual['requiredTests'].get(name+'()')=='Passed' for name in expected_tests)
peer_log=result.parent/'layer2-peer.log'
peer_records=[json.loads(line.split('LAYER2_REQUEST ',1)[1]) for line in peer_log.read_text().splitlines() if 'LAYER2_REQUEST ' in line]
assert len(peer_records)==9 and all(r['accepted'] for r in peer_records)
assert {t:sum(r['transport']==t for r in peer_records) for t in ['rpc','rest','ws']}=={'rpc':3,'rest':3,'ws':3}
examples=read(root/'.tools/examples-verified.json')
assert (root/'.tools/examples-verified.json').stat().st_mtime>=start['startedAt']
assert examples['targets']==['OntExamples','OntCryptoExtraExamples','OntLayer2Examples']
assert examples['destinations']==['current macOS','arm64-apple-ios16.0-simulator']
for path,sha in examples['sourceSHA256'].items():assert digest(root/path)==sha,path
for target in examples['targets']:
    for suffix in ['', '-iOS']:
        example_log=Path(examples['run'])/(target+suffix+'.log')
        assert example_log.stat().st_mtime>=start['startedAt'] and 'Build complete!' in example_log.read_text()
        assert not re.search(r'/(?:Examples|Sources)/[^\n]*\.swift:\d+(?::\d+)?: warning:',example_log.read_text())
assert '** BUILD SUCCEEDED **' in (args.gate/'ios-build.log').read_text()
for log in args.gate.glob('*.log'):
    assert not re.search(r'/ontology-swift/(?:Sources|Tests|Tools/KeychainHost|Packages/(?:ont-layer2|ont-crypto-extra)/(?:Sources|Tests))/[^\n]*\.swift:\d+(?::\d+)?: warning:',log.read_text()),log.name
sdk=root.parent/'ontology-go-sdk'
assert subprocess.check_output(['git','-C',str(sdk),'rev-parse','HEAD'],text=True).strip()==revision
assert not subprocess.check_output(['git','-C',str(sdk),'status','--porcelain'],text=True).strip()
record={'stage':9,'status':'current-toolchain stages 0-9 technical gate passed; final functionality/release audit remains open',
        'goSDKRevision':revision,'declarations':{'allMapped':770,'all':770,'phase9':21,'phase9PublicFields':18,'originalGoTests':46},
        'toolchain':{'swift':subprocess.check_output(['xcrun','swift','--version'],text=True).strip(),'xcode':subprocess.check_output(['xcodebuild','-version'],text=True).strip()},
        'gate':str(args.gate.resolve()),'priorPhase8':prior,'nativeLayer2':native,'nativeLoopback':loopback,'hosted':actual,
        'hostedLayer2PeerRequests':peer_records,'compiledExamples':examples,'sourceSHA256':source_hashes(),
        'notVerified':['Swift 6.1 paired environment','actual iOS 16 runtime','physical device','actual blockchain node, assets, credential deployment and state-root consensus','remote CI'],
        'remaining':['final requirement-by-requirement functionality/public-field/original-Go-test scenario audit','release distribution audit','all required release environments; full objective remains active']}
assert args.output is not None
args.output.write_text(json.dumps(record,indent=2)+'\n')
print('Stages 0-9 technical gate passed: 770 mappings, 12 actual Layer2 tests, native/hosted loopback, 180 actual hosted tests; final functionality/release audit remains open')
