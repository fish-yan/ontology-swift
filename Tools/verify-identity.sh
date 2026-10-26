#!/bin/bash
# Identity milestone only. Full wallet/Keychain acceptance remains pending.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
cmp Tests/OntMigrationTests/Fixtures/identity.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/identity.json
cmp Tests/OntMigrationTests/IdentityVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/IdentityVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./identity -verify ../../Tests/OntMigrationTests/Fixtures/identity.json
export ONT_IDENTITY_NATIVE_RECORDS="$root/.tools/swift-identity-native.json"
export ONT_IDENTITY_EXTRA_RECORDS="$root/.tools/swift-identity-extra.json"
swift_bin="${ONT_SWIFT:-swift}"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    "$swift_bin" test
    "$swift_bin" test --package-path Packages/ont-crypto-extra
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./identity -verify-swift ../../.tools/swift-identity-native.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./identity -verify-swift ../../.tools/swift-identity-extra.json
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests Packages/ont-crypto-extra/Sources/OntCryptoExtra Packages/ont-crypto-extra/Tests/OntCryptoExtraTests
# In CI the complete stage 2 gate has just built both iOS targets and run both
# full suites with the output environment above. Only recheck emitted evidence.
if [[ "${1:-}" == "--verify-outputs" ]]; then exit 0; fi
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
cd Packages/ont-crypto-extra
xcodebuild -scheme ont-crypto-extra -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/ExtraDerivedData CODE_SIGNING_ALLOWED=NO build
