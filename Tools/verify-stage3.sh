#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage3.sh SIMULATOR_UDID}"
export ONT_IDENTITY_NATIVE_RECORDS="$root/.tools/swift-identity-native.json"
export ONT_IDENTITY_EXTRA_RECORDS="$root/.tools/swift-identity-extra.json"
export ONT_WALLET_NATIVE_RECORDS="$root/.tools/swift-wallet-native.json"
export ONT_WALLET_EXTRA_RECORDS="$root/.tools/swift-wallet-extra.json"
export ONT_FILE_EXISTENCE_RECORDS="$root/.tools/swift-file-existence.json"
# Complete suites/crypto reverse verification and both iOS builds run once.
bash Tools/verify-stage2.sh
bash Tools/verify-wallet-foundation.sh
bash Tools/verify-identity.sh --verify-outputs
bash Tools/verify-wallet.sh --verify-outputs
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./fileexistence -verify ../../Tests/OntMigrationTests/Fixtures/file-existence.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./fileexistence -verify ../../.tools/swift-file-existence.json
bash Tools/verify-keychain-host.sh "$udid"
python3 - <<'PY'
import json
from pathlib import Path
entries=json.loads(Path('docs/go-api.json').read_text())
wallet=[entry for entry in entries if entry['stage']==3]
assert len(wallet)==82 and all(e['status']=='implemented' and e.get('swiftAPI') and e.get('test') for e in wallet), 'Incomplete phase 3 mapping'
assert len(entries)==770, 'Full SDK scope changed'
evidence=json.loads(Path('.tools/keychain-host-verified.json').read_text())
assert evidence['summary']['passedTests']>=8 and evidence['summary']['skippedTests']==0 and evidence['summary']['failedTests']==0
print('Stage 3 local gate passed: 82 declarations reconciled and real simulator Keychain verified; physical/minimum-runtime publishing checks remain separate')
PY
