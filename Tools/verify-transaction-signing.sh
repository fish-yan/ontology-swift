#!/bin/bash
# Stage 4 signing increment; does not accept the complete phase or contact a node.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
cmp Tests/OntMigrationTests/Fixtures/transaction-signing.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/transaction-signing.json
cmp Tests/OntMigrationTests/TransactionSigningVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/TransactionSigningVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./transactionsigning -verify ../../Tests/OntMigrationTests/Fixtures/transaction-signing.json
export ONT_TRANSACTION_SIGNATURES_NATIVE="$root/.tools/swift-transaction-signatures-native.json"
export ONT_TRANSACTION_SIGNATURES_EXTRA="$root/.tools/swift-transaction-signatures-extra.json"
swift_bin="${ONT_SWIFT:-swift}"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    "$swift_bin" test
    "$swift_bin" test --package-path Packages/ont-crypto-extra
fi
for group in native extra; do
    Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./transactionsigning -verify-swift "../../.tools/swift-transaction-signatures-$group.json"
done
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests Packages/ont-crypto-extra/Sources/OntCryptoExtra Packages/ont-crypto-extra/Tests/OntCryptoExtraTests
if [[ "${1:-}" == "--verify-outputs" ]]; then exit 0; fi
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
(
    cd Packages/ont-crypto-extra
    xcodebuild -scheme ont-crypto-extra -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/ExtraDerivedData CODE_SIGNING_ALLOWED=NO build
)
