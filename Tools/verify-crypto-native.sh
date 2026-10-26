#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-fixture
swift_bin="${ONT_SWIFT:-swift}"
ONT_NATIVE_CRYPTO_SIGNATURES="$root/.tools/native-crypto-signatures.json" "$swift_bin" test
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./crypto -verify-swift ../../.tools/native-crypto-signatures.json -group native
