"""Validate traceability inventories, not final equivalence or release approval."""
import hashlib
import json
import re
from pathlib import Path

root=Path(__file__).resolve().parent.parent
source=json.loads((root/'docs/go-source-audit.json').read_text())
index=json.loads((root/'docs/go-tests.json').read_text())
scenarios=json.loads((root/'docs/go-test-scenarios.json').read_text())
identity=lambda r:(r['file'],r['name'])
assert len(source['tests'])==46 and len(source['publicFields'])==255
assert {identity(r) for r in source['tests']}=={identity(r) for r in index}=={identity(r) for r in scenarios['originalTests']}
actual={identity(r):r for r in source['tests']}
names=set()
for folder in ['Tests/OntMigrationTests','Packages/ont-crypto-extra/Tests/OntCryptoExtraTests','Packages/ont-layer2/Tests/OntLayer2Tests','Tools/KeychainHost']:
    for p in (root/folder).glob('*.swift'):
        names.update(re.findall(r'@Test\b(?:(?!@Test).)*?\bfunc\s+(\w+)\s*\(',p.read_text(),re.S))
for row in scenarios['originalTests']:
    ast=actual[identity(row)]
    assert row['sourceSHA256']==ast['sourceSHA256']==hashlib.sha256((root.parent/'ontology-go-sdk'/row['file']).read_bytes()).hexdigest()
    assert row['originalCalls']==ast['calls'] and row['originalLoopConditions']==ast['loopConditions']
    assert row['dataReuse'] and row['remainingBoundary'] and row['originalExecution'].startswith('not run:')
    assert row['fixtures'] and all((root/path).is_file() for path in row['fixtures'])
    assert row['swiftTests'] and all(name in names for name in row['swiftTests'])
api=json.loads((root/'docs/go-api.json').read_text())
assert len(api)==770 and all(r['status']=='implemented' and r.get('swiftAPI') and r.get('test') for r in api)
assert all(any(name in r['test'] for name in names) for r in api)
# Ensure each raw Java/native script assignment is present, not merely another
# deterministic test of the same entry point. These literals contain only hex.
original=actual[('ont_sdk_test.go','TestOntologySdk_TrabsferFrom')]
literals=[json.loads(s) for s in original['stringLiterals'] if re.fullmatch(r'"[0-9a-fA-F]{64,}"',s)]
payload=json.loads((root/'Tests/OntMigrationTests/Fixtures/native-payload.json').read_text())
records=[r for r in payload['records'] if r['id'].startswith('original-TestOntologySdk_TrabsferFrom-')]
assert len(literals)==len(records)==6
assert [r['scriptHex'] for r in records]==literals
assert len(payload['records'])==87 and len(payload['events'])==17
assert sum(r['swiftValid'] for r in payload['records'])==80
assert sum(r.get('goError')=='unexpected EOF' for r in records)==2
# A reviewed row is a human source/test audit, not a name-based equivalence proof.
# Freeze its supporting sources so a later implementation change reopens review.
fields=json.loads((root/'docs/go-field-adapters.json').read_text())
field_identity=lambda r:(r['file'],r['owner'],r['name'])
original_fields={field_identity(r):r for r in source['publicFields']}
reviewed={field_identity(r['go']):r for r in fields['reviewedFields']}
pending={field_identity(r):r for r in fields['pendingFields']}
assert fields['goSDKRevision']==source['goSDKRevision']
assert len(reviewed)==len(fields['reviewedFields'])==255
assert len(pending)==len(fields['pendingFields'])==0
assert not reviewed.keys() & pending.keys()
assert reviewed.keys() | pending.keys()==original_fields.keys()
for key,row in reviewed.items():
    assert row['go']==original_fields[key] and row['review']=='source-and-test-reviewed'
    assert row['swiftType'] and row['swiftMember'] and row['behavior'] and row['adaptation']
    assert hashlib.sha256((root/row['swiftSource']).read_bytes()).hexdigest()==row['swiftSourceSHA256']
    assert row['swiftTests'] and all(name in names for name in row['swiftTests'])
    assert row['fixtures'] and all((root/path).is_file() for path in row['fixtures'])
assert all(row==original_fields[key] for key,row in pending.items())
for path,expected in fields['supportingSHA256'].items():
    assert hashlib.sha256((root/path).read_bytes()).hexdigest()==expected, f'Field audit source changed: {path}'
external=fields['externalFields']
assert len(external)==26
assert {(r['owner'],r['name']) for r in external}=={
    ('ProtectedKey',n) for n in ['Address','EncAlg','Key','Alg','Salt','Hash','Param']
} | {('ScryptParam',n) for n in ['P','N','R','DKLen']} \
  | {('Account',n) for n in ['PrivateKey','PublicKey','Address','SigScheme']} \
  | {('RangeProof',n) for n in ['LeftPath','InnerNodes','Leaves']} \
  | {('ProofInnerNode',n) for n in ['Height','Size','Version','Left','Right']} \
  | {('ProofLeafNode',n) for n in ['Key','ValueHash','Version']}
for row in external:
    if row['owner'] in ['ProtectedKey','ScryptParam']:
        assert (row['module'],row['version'],row['file'])==('github.com/ontio/ontology-crypto','v1.2.2','keypair/encrypt.go')
    elif row['owner']=='Account':
        assert (row['module'],row['version'],row['file'])==('github.com/ontio/ontology','v1.18.0-go-sdk','account/account.go')
    else:
        assert (row['module'],row['version'])==('github.com/tendermint/iavl','v0.14.0')
        assert row['file']==('proof_range.go' if row['owner']=='RangeProof' else 'proof.go')
    assert row['swiftSource'] in fields['supportingSHA256']
    assert row['behavior'] and row['swiftMember']
    assert all(name in names for name in row['swiftTests'])
    assert all((root/path).is_file() for path in row['fixtures'])
assert fields['externalNamedTypes']==source['externalNamedTypes']
assert {(r['file'],r['name'],r['type'],r['importPath']) for r in source['externalNamedTypes']}=={
    ('account.go','Account','account.Account','github.com/ontio/ontology/account'),
    ('utils/store_proof.go','Layer2StoreProof','iavl.RangeProof','github.com/tendermint/iavl')}
for row in source['externalNamedTypes']:
    assert row['sourceSHA256']==hashlib.sha256((root.parent/'ontology-go-sdk'/row['file']).read_bytes()).hexdigest()
assert 'review all 255 public/embedded field adapters' not in scenarios['remaining']
assert 'docs/go-field-adapters.json' in scenarios['fieldAudit']
print('Traceability checked: 46 original scenarios, all 255 SDK fields reviewed, 2 external named types / 26 external fields, 770 API test references, 6 exact original scripts; final equivalence/release audit still open')
