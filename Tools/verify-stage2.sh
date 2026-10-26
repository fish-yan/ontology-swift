#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
for name in compatibility cryptography addresses protection accounts hd-public key-helpers; do
    cmp "Tests/OntMigrationTests/Fixtures/$name.json" "Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/$name.json"
done
for name in AddressVectors ProtectionVectors AccountVectors KeyHelperVectors; do
    cmp "Tests/OntMigrationTests/$name.swift" "Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/$name.swift"
done
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-fixture
for pair in wif:wif hd:hd addresses:addresses protection:protection accounts:accounts hdpublic:hd-public keyhelpers:key-helpers; do
    tool="${pair%%:*}"
    fixture="${pair#*:}"
    Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly "./$tool" -verify "../../Tests/OntMigrationTests/Fixtures/$fixture.json"
done
export ONT_NATIVE_CRYPTO_SIGNATURES="$root/.tools/native-crypto-signatures.json"
export ONT_PRODUCTION_EXTRA_SIGNATURES="$root/.tools/production-extra-signatures.json"
export ONT_WIF_RECORDS="$root/.tools/swift-wif.json"
export ONT_HD_RECORDS="$root/.tools/swift-hd.json"
export ONT_ADDRESS_RECORDS="$root/.tools/swift-addresses.json"
export ONT_PROTECTED_RECORDS="$root/.tools/swift-protection.json"
export ONT_ACCOUNT_RECORDS="$root/.tools/swift-accounts.json"
export ONT_GENERATED_ACCOUNTS="$root/.tools/generated-accounts.json"
export ONT_ACCOUNT_NATIVE_SIGNATURES="$root/.tools/account-native-signatures.json"
export ONT_ACCOUNT_EXTRA_SIGNATURES="$root/.tools/account-extra-signatures.json"
export ONT_HD_PUBLIC_RECORDS="$root/.tools/swift-hd-public.json"
export ONT_KEY_HELPER_RECORDS="$root/.tools/swift-key-helpers.json"
# Stage 1 invokes each complete Swift suite once and keeps its protocol/AST/iOS gates.
bash Tools/verify-stage1.sh
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/native-crypto-signatures.json -group native
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/production-extra-signatures.json -group extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/account-native-signatures.json -group native -account-defaults
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/account-extra-signatures.json -group extra -account-defaults
for pair in wif:swift-wif hd:swift-hd addresses:swift-addresses protection:swift-protection accounts:swift-accounts hdpublic:swift-hd-public keyhelpers:swift-key-helpers; do
    tool="${pair%%:*}"
    artifact="${pair#*:}"
    Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly "./$tool" -verify "../../.tools/$artifact.json"
done
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./accounts -verify-generated ../../.tools/generated-accounts.json
python3 - <<'PY'
import json
from pathlib import Path
entries = json.loads(Path('docs/go-api.json').read_text())
crypto = [entry for entry in entries if entry['stage'] == 2]
assert len(crypto) == 124, 'Unexpected phase 2 inventory'
assert all(e['status'] == 'implemented' and e.get('swiftAPI') and e.get('test') for e in crypto), 'Incomplete phase 2 evidence mapping'
print('Phase 2 audit reconciled 124 declarations; runtime/device publishing checks remain separate')
PY
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" format lint --strict --recursive Packages/ont-crypto-extra/Sources/OntCryptoExtra Packages/ont-crypto-extra/Tests/OntCryptoExtraTests
cd Packages/ont-crypto-extra
xcodebuild -scheme ont-crypto-extra -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/ExtraDerivedData CODE_SIGNING_ALLOWED=NO build
