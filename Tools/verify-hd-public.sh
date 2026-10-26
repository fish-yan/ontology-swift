#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
cmp Tests/OntMigrationTests/Fixtures/hd-public.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/hd-public.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./hdpublic -verify ../../Tests/OntMigrationTests/Fixtures/hd-public.json
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" test
ONT_HD_PUBLIC_RECORDS="$root/.tools/swift-hd-public.json" "$swift_bin" test --package-path Packages/ont-crypto-extra
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./hdpublic -verify ../../.tools/swift-hd-public.json
