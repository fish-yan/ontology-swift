#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 Tools/check-baseline.py
# Explicit fixture regeneration changes random signature samples; review the diff.
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly . -output ../../Tests/OntMigrationTests/Fixtures/compatibility.json
cp Tests/OntMigrationTests/Fixtures/compatibility.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/compatibility.json

Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./core
