#!/bin/bash
# Offline stage 4 increment. Does not claim full phase acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./contractparams -verify ../../Tests/OntMigrationTests/Fixtures/contract-parameters.json
export ONT_CONTRACT_PARAMETER_RECORDS="$root/.tools/swift-contract-parameters.json"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    bash Tools/verify-transaction-signing.sh
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./contractparams -verify-swift ../../.tools/swift-contract-parameters.json
audit_dir="$(mktemp -d "$root/.tools/parameters-inventory.XXXXXX")"
trap 'rm -rf "$audit_dir"' EXIT
cp docs/*-coverage.json "$audit_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -output "$audit_dir"
cmp docs/go-api.json "$audit_dir/go-api.json"
cmp docs/go-tests.json "$audit_dir/go-tests.json"
