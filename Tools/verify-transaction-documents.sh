#!/bin/bash
# Transaction helper increment, including the pinned core's legacy EIP155 path.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
case "${1:-}" in
    ""|--verify-outputs) ;;
    *) echo "Usage: $0 [--verify-outputs]" >&2; exit 2 ;;
esac
cmp Tests/OntMigrationTests/Fixtures/transaction-documents.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/transaction-documents.json
cmp Tests/OntMigrationTests/TransactionDocumentVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/TransactionDocumentVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ethereumtx -verify ../../Tests/OntMigrationTests/Fixtures/ethereum-transactions.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./txdocuments -verify ../../Tests/OntMigrationTests/Fixtures/transaction-documents.json
export ONT_ETHEREUM_TRANSACTION_RECORDS="$root/.tools/swift-ethereum-transactions.json"
export ONT_TRANSACTION_DOCUMENTS_NATIVE="$root/.tools/swift-transaction-documents-native.json"
export ONT_TRANSACTION_DOCUMENTS_EXTRA="$root/.tools/swift-transaction-documents-extra.json"
if [[ "${1:-}" != "--verify-outputs" ]]; then
    bash Tools/verify-native-payload.sh
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ethereumtx -verify-swift ../../.tools/swift-ethereum-transactions.json
for group in native extra; do
    Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./txdocuments -verify-swift "../../.tools/swift-transaction-documents-$group.json"
done
