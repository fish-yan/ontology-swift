#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
cmp Tests/OntMigrationTests/Fixtures/protection.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/protection.json
cmp Tests/OntMigrationTests/ProtectionVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/ProtectionVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./protection -verify ../../Tests/OntMigrationTests/Fixtures/protection.json
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" test
ONT_PROTECTED_RECORDS="$root/.tools/swift-protection.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./protection -verify ../../.tools/swift-protection.json
