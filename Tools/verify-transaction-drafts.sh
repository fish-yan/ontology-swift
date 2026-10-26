#!/bin/bash
# Stage 4 increment only; signature/script execution and full stage acceptance
# remain separate. No node connection, broadcasting or Keychain access.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./transactiondraft -verify ../../Tests/OntMigrationTests/Fixtures/transaction-draft.json
export ONT_TRANSACTION_DRAFT_RECORDS="$root/.tools/swift-transaction-draft.json"
swift_bin="${ONT_SWIFT:-swift}"
if [[ "${1:-}" != "--verify-outputs" ]]; then "$swift_bin" test; fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./transactiondraft -verify ../../.tools/swift-transaction-draft.json
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests
if [[ "${1:-}" == "--verify-outputs" ]]; then exit 0; fi
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
