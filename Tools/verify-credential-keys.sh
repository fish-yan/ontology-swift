#!/bin/bash
# Phase 8 resolution/trust increment, not credential signature verification.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
cmp Tests/OntMigrationTests/Fixtures/credential-keys.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/credential-keys.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialkeys -verify ../../Tests/OntMigrationTests/Fixtures/credential-keys.json
run_dir="$(mktemp -d "$root/.tools/credential-keys.XXXXXX")"
export ONT_CREDENTIAL_KEYS_NATIVE="$run_dir/swift-native.json"
export ONT_CREDENTIAL_KEYS_EXTRA="$run_dir/swift-extra.json"
"${ONT_SWIFT:-swift}" test --filter 'credentialKey|credentialIssuerTrust' 2>&1 | tee "$run_dir/native.log"
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-crypto-extra --filter credentialKeysExtra 2>&1 | tee "$run_dir/extra.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialkeys -verify ../../Tests/OntMigrationTests/Fixtures/credential-keys.json -swift "$ONT_CREDENTIAL_KEYS_NATIVE" -group native
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialkeys -verify ../../Tests/OntMigrationTests/Fixtures/credential-keys.json -swift "$ONT_CREDENTIAL_KEYS_EXTRA" -group extra
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Tests/OntMigrationTests/CredentialKeyTests.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/CredentialKeyTests.swift
cp docs/*-coverage.json "$run_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run_dir"
cmp docs/go-api.json "$run_dir/go-api.json"
cmp docs/go-tests.json "$run_dir/go-tests.json"
cp "$ONT_CREDENTIAL_KEYS_NATIVE" .tools/swift-credential-keys-native.json
cp "$ONT_CREDENTIAL_KEYS_EXTRA" .tools/swift-credential-keys-extra.json
printf 'Credential key increment verified; fresh results: %s\n' "$run_dir"
