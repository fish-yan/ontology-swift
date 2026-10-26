#!/bin/bash
# Incremental checks only; this is not the complete stage 3 acceptance gate.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./identityid -verify ../../Tests/OntMigrationTests/Fixtures/identity-id.json
export ONT_IDENTITY_ID_RECORDS="$root/.tools/swift-identity-id.json"
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" test --filter 'walletSnapshot|keychainConfiguration|walletWorker|keychainWallet|identityIDs'
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./identityid -verify ../../.tools/swift-identity-id.json
"$swift_bin" format lint --strict --recursive Sources/OntWallet
"$swift_bin" format lint --strict Tests/OntMigrationTests/WalletStorageTests.swift Tests/OntMigrationTests/IdentityIDTests.swift
