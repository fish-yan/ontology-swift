#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
cmp Tests/OntMigrationTests/Fixtures/cryptography.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/cryptography.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-fixture
swift_bin="${ONT_SWIFT:-swift}"
ONT_PRODUCTION_EXTRA_SIGNATURES="$root/.tools/production-extra-signatures.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/production-extra-signatures.json -group extra
