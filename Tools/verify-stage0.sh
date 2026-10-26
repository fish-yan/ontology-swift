#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" --version
python3 Tools/check-baseline.py
python3 Tools/check-vendored.py
python3 Tools/check-package-locks.py
Tools/go-env.sh -C Tools/GoFixtures test -mod=readonly .
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./core -output ../../.tools/core-from-go.json
cmp Tests/OntMigrationTests/Fixtures/core.json .tools/core-from-go.json
cmp Tests/OntMigrationTests/Fixtures/compatibility.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/compatibility.json
ONT_SWIFT_SIGNATURES="$root/.tools/swift-signatures.json" "$swift_bin" test
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly . -verify-group base -verify-swift ../../.tools/swift-signatures.json
ONT_EXTRA_SIGNATURES="$root/.tools/extra-signatures.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly . -verify-group extra -verify-swift ../../.tools/extra-signatures.json
"$swift_bin" build --package-path Packages/ont-layer2
