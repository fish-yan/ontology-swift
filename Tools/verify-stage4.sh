#!/bin/bash
# Full current-toolchain gate. Previous phase checks run once; phase 4 reuses
# those actual Swift outputs and adds hosted simulator transaction execution.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage4.sh SIMULATOR_UDID}"
export ONT_STAGE4_HOSTED=1
export ONT_TRANSACTION_DRAFT_RECORDS="$root/.tools/swift-transaction-draft.json"
export ONT_TRANSACTION_SIGNATURES_NATIVE="$root/.tools/swift-transaction-signatures-native.json"
export ONT_TRANSACTION_SIGNATURES_EXTRA="$root/.tools/swift-transaction-signatures-extra.json"
export ONT_CONTRACT_PARAMETER_RECORDS="$root/.tools/swift-contract-parameters.json"
export ONT_NATIVE_PAYLOAD_RECORDS="$root/.tools/swift-native-payload.json"
export ONT_ETHEREUM_TRANSACTION_RECORDS="$root/.tools/swift-ethereum-transactions.json"
export ONT_TRANSACTION_DOCUMENTS_NATIVE="$root/.tools/swift-transaction-documents-native.json"
export ONT_TRANSACTION_DOCUMENTS_EXTRA="$root/.tools/swift-transaction-documents-extra.json"
bash Tools/verify-stage3.sh "$udid"
for script in transaction-drafts transaction-signing contract-parameters native-payload transaction-documents; do
    bash "Tools/verify-$script.sh" --verify-outputs
done
python3 - <<'PY'
import json
from pathlib import Path
entries=json.loads(Path('docs/go-api.json').read_text())
phase=[e for e in entries if e['stage']==4]
review=json.loads(Path('docs/stage4-api-responsibilities.json').read_text())['reviewedDeclarations']
assert len(review)==8
for item in review:
    matches=[e for e in entries if (e['file'],e['name'])==(item['file'],item['name'])]
    assert len(matches)==1 and matches[0]['stage']==item['stage'] and (matches[0]['status']=='implemented' if item['status']=='implemented' else matches[0]['status'] in ['pending','implemented'])
assert sum(item['status']=='pending' for item in review)==6
assert len(entries)==770 and len(phase)==23, (len(entries),len(phase))
assert all(e['status']=='implemented' and e.get('swiftAPI') and e.get('test') for e in phase), 'Incomplete phase 4 mapping'
assert sum(e['status']=='implemented' for e in entries)>=279, 'Lost previously mapped coverage'
result=json.loads(Path('.tools/keychain-host-verified.json').read_text())
assert result['summary']['failedTests']==0 and result['summary']['skippedTests']==0
assert result['summary']['passedTests']>=28
print(f"Stage 4 local gate passed: 23 phase declarations, {sum(e['status']=='implemented' for e in entries)}/770 mapped, hosted simulator transaction and Keychain tests passed; minimum compiler/runtime/device release checks remain pending")
PY
