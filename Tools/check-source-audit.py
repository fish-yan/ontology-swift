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
assert len(reviewed)==len(fields['reviewedFields'])==85
assert len(pending)==len(fields['pendingFields'])==170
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
assert len(external)==11
assert {(r['owner'],r['name']) for r in external}=={
    ('ProtectedKey',n) for n in ['Address','EncAlg','Key','Alg','Salt','Hash','Param']
} | {('ScryptParam',n) for n in ['P','N','R','DKLen']}
for row in external:
    assert row['module']=='github.com/ontio/ontology-crypto' and row['version']=='v1.2.2'
    assert row['file']=='keypair/encrypt.go' and row['swiftSource'] in fields['supportingSHA256']
    assert row['behavior'] and row['swiftMember']
    assert all(name in names for name in row['swiftTests'])
    assert all((root/path).is_file() for path in row['fixtures'])
# No false assertion that all 255 fields are semantically reviewed yet.
assert 'review all 255 public/embedded field adapters' in scenarios['remaining']
print('Traceability checked: 46 original scenarios, 255 field inventory entries (85 reviewed, 170 pending), 11 external key/KDF fields, 770 API test references, 6 exact original scripts; final equivalence audit still open')
