#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
python3 Tools/check-vendored.py
cmp Tests/OntMigrationTests/Fixtures/addresses.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/addresses.json
cmp Tests/OntMigrationTests/AddressVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/AddressVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./addresses -verify ../../Tests/OntMigrationTests/Fixtures/addresses.json
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" test
ONT_ADDRESS_RECORDS="$root/.tools/swift-addresses.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./addresses -verify ../../.tools/swift-addresses.json
