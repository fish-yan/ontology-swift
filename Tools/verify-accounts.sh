#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
cmp Tests/OntMigrationTests/Fixtures/accounts.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/accounts.json
cmp Tests/OntMigrationTests/AccountVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/AccountVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./accounts -verify ../../Tests/OntMigrationTests/Fixtures/accounts.json
swift_bin="${ONT_SWIFT:-swift}"
ONT_ACCOUNT_NATIVE_SIGNATURES="$root/.tools/account-native-signatures.json" "$swift_bin" test
ONT_ACCOUNT_RECORDS="$root/.tools/swift-accounts.json" ONT_GENERATED_ACCOUNTS="$root/.tools/generated-accounts.json" ONT_ACCOUNT_EXTRA_SIGNATURES="$root/.tools/account-extra-signatures.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./accounts -verify ../../.tools/swift-accounts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./accounts -verify-generated ../../.tools/generated-accounts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/account-native-signatures.json -group native -account-defaults
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/account-extra-signatures.json -group extra -account-defaults
