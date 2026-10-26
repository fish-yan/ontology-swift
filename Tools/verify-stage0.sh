#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
cmp Tests/OntMigrationTests/Fixtures/compatibility.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/compatibility.json
ONT_SWIFT_SIGNATURES="$root/.tools/swift-signatures.json" swift test
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly . -verify-swift ../../.tools/swift-signatures.json
ONT_EXTRA_SIGNATURES="$root/.tools/extra-signatures.json" swift test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly . -verify-swift ../../.tools/extra-signatures.json
swift build --package-path Packages/ont-layer2
