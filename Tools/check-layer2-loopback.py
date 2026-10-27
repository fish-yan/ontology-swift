"""Check actual Foundation test names plus the owned peer's accepted requests."""
import argparse
import json
import re
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--run', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
log = (args.run/'swift-tests.log').read_text()
expected = {
    'layer2FoundationRPCQueriesActualGoPeerAndUsesIndependentTrustRoot',
    'layer2FoundationRESTQueriesActualGoPeerAndUsesIndependentTrustRoot',
    'layer2FoundationWebSocketQueriesActualGoPeerAndClosesCleanly'}
actual = set(re.findall(r'Test (layer2Foundation\w+)\(\) passed after',log))
assert actual == expected and 'with 3 tests' in log
assert not re.search(r'Test .* failed|Test .* skipped',log)
records = [json.loads(line.split('LAYER2_REQUEST ',1)[1]) for line in (args.run/'peer.log').read_text().splitlines() if 'LAYER2_REQUEST ' in line]
assert len(records) == 9 and all(r['accepted'] for r in records),records
assert {t:sum(r['transport']==t for r in records) for t in ['rpc','rest','ws']} == {'rpc':3,'rest':3,'ws':3}
args.output.write_text(json.dumps({'run':str(args.run.resolve()),'actuallyPassed':sorted(actual),'requests':records,'skippedTests':[],'scope':'Actual Foundation loopback only; no blockchain node or state-root consensus'},indent=2)+'\n')
print('Verified 3 actual Foundation Layer2 tests and 9 accepted RPC/REST/WebSocket requests')
