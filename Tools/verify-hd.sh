#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
python3 Tools/check-vendored.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./hd -verify ../../Tests/OntMigrationTests/Fixtures/hd.json
swift_bin="${ONT_SWIFT:-swift}"
ONT_HD_RECORDS="$root/.tools/swift-hd.json" "$swift_bin" test
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./hd -verify ../../.tools/swift-hd.json
