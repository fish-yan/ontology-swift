#!/bin/bash
# Wallet business/storage-transaction gate. Entitled Keychain runtime validation
# is separate and must pass before accepting the complete wallet phase.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
for name in WalletVectors WalletTestStorage; do
    cmp "Tests/OntMigrationTests/$name.swift" "Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/$name.swift"
done
cmp Tests/OntMigrationTests/Fixtures/wallet.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/wallet.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./wallet -verify ../../Tests/OntMigrationTests/Fixtures/wallet.json
export ONT_WALLET_NATIVE_RECORDS="$root/.tools/swift-wallet-native.json"
export ONT_WALLET_EXTRA_RECORDS="$root/.tools/swift-wallet-extra.json"
swift_bin="${ONT_SWIFT:-swift}"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    "$swift_bin" test
    "$swift_bin" test --package-path Packages/ont-crypto-extra
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./wallet -verify-swift ../../.tools/swift-wallet-native.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./wallet -verify-swift ../../.tools/swift-wallet-extra.json
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests Packages/ont-crypto-extra/Tests/OntCryptoExtraTests
if [[ "${1:-}" == "--verify-outputs" ]]; then exit 0; fi
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
cd Packages/ont-crypto-extra
xcodebuild -scheme ont-crypto-extra -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/ExtraDerivedData CODE_SIGNING_ALLOWED=NO build
