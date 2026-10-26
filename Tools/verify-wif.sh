#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./wif -verify ../../Tests/OntMigrationTests/Fixtures/wif.json
swift_bin="${ONT_SWIFT:-swift}"
ONT_WIF_RECORDS="$root/.tools/swift-wif.json" "$swift_bin" test
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./wif -verify ../../.tools/swift-wif.json
