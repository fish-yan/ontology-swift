#!/bin/bash
# Phase 8 lifecycle increment. All Go network calls target local test peers.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
cmp Tests/OntMigrationTests/Fixtures/credential-records.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/credential-records.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialrecords -verify ../../Tests/OntMigrationTests/Fixtures/credential-records.json
run_dir="$(mktemp -d "$root/.tools/credential-records.XXXXXX")"
export ONT_CREDENTIAL_RECORDS="$run_dir/swift-records.json"
export ONT_CREDENTIAL_RECORDS_EXTRA="$run_dir/swift-extra.json"
"${ONT_SWIFT:-swift}" test --filter credentialRecords 2>&1 | tee "$run_dir/native.log"
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-crypto-extra --filter credentialRecordsExtra 2>&1 | tee "$run_dir/extra.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialrecords -verify ../../Tests/OntMigrationTests/Fixtures/credential-records.json -swift "$ONT_CREDENTIAL_RECORDS" -extra-swift "$ONT_CREDENTIAL_RECORDS_EXTRA"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Sources/OntSDK/OntologySDK+Credentials.swift Tests/OntMigrationTests/CredentialRecordTests.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/CredentialRecordTests.swift
cp docs/*-coverage.json "$run_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run_dir"
cmp docs/go-api.json "$run_dir/go-api.json"
cmp docs/go-tests.json "$run_dir/go-tests.json"
cp "$ONT_CREDENTIAL_RECORDS" .tools/swift-credential-records.json
cp "$ONT_CREDENTIAL_RECORDS_EXTRA" .tools/swift-credential-records-extra.json
printf 'Credential record increment verified; fresh results: %s\n' "$run_dir"
