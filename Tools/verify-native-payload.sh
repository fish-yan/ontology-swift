#!/bin/bash
# Strict finite native transfer recognition; no node or VM execution.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativepayload -verify ../../Tests/OntMigrationTests/Fixtures/native-payload.json
export ONT_NATIVE_PAYLOAD_RECORDS="$root/.tools/swift-native-payload.json"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    bash Tools/verify-contract-parameters.sh
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativepayload -verify-swift ../../.tools/swift-native-payload.json
