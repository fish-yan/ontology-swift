#!/bin/bash
# Phase 8 signing increment. Frozen Go signatures are never regenerated here.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
cmp Tests/OntMigrationTests/Fixtures/credential-signing.json Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/Fixtures/credential-signing.json
cmp Tests/OntMigrationTests/CredentialSigningVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/CredentialSigningVectors.swift
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialsigning -verify ../../Tests/OntMigrationTests/Fixtures/credential-signing.json
run_dir="$(mktemp -d "$root/.tools/credential-signing.XXXXXX")"
export ONT_CREDENTIAL_SIGNATURES_NATIVE="$run_dir/swift-native.json"
export ONT_CREDENTIAL_SIGNATURES_EXTRA="$run_dir/swift-extra.json"
"${ONT_SWIFT:-swift}" test --filter credentialService 2>&1 | tee "$run_dir/native.log"
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-crypto-extra --filter credentialService 2>&1 | tee "$run_dir/extra.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialsigning -verify ../../Tests/OntMigrationTests/Fixtures/credential-signing.json -swift "$ONT_CREDENTIAL_SIGNATURES_NATIVE" -group native
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialsigning -verify ../../Tests/OntMigrationTests/Fixtures/credential-signing.json -swift "$ONT_CREDENTIAL_SIGNATURES_EXTRA" -group extra
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Tests/OntMigrationTests/CredentialServiceTests.swift Tests/OntMigrationTests/CredentialSigningVectors.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/CredentialServiceTests.swift Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/CredentialSigningVectors.swift
cp docs/*-coverage.json "$run_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run_dir"
cmp docs/go-api.json "$run_dir/go-api.json"
cmp docs/go-tests.json "$run_dir/go-tests.json"
cp "$ONT_CREDENTIAL_SIGNATURES_NATIVE" .tools/swift-credential-signatures-native.json
cp "$ONT_CREDENTIAL_SIGNATURES_EXTRA" .tools/swift-credential-signatures-extra.json
printf 'Credential signing increment verified; fresh results: %s\n' "$run_dir"
