#!/bin/bash
# Phase 8 codec increment. Does not verify signatures, a node or phase acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialmodels -verify ../../Tests/OntMigrationTests/Fixtures/credential-models.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialjwt -verify ../../Tests/OntMigrationTests/Fixtures/credential-jwt.json
run_dir="$(mktemp -d "$root/.tools/credential-codecs.XXXXXX")"
export ONT_CREDENTIAL_MODEL_RECORDS="$run_dir/swift-models.json"
export ONT_CREDENTIAL_JWT_RECORDS="$run_dir/swift-jwt.json"
"${ONT_SWIFT:-swift}" test --filter 'credentialModel|credentialSigning|credentialConstants|credentialTyped|credentialJWT' 2>&1 | tee "$run_dir/swift-tests.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialmodels -verify ../../Tests/OntMigrationTests/Fixtures/credential-models.json -swift "$ONT_CREDENTIAL_MODEL_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialjwt -verify ../../Tests/OntMigrationTests/Fixtures/credential-jwt.json -swift "$ONT_CREDENTIAL_JWT_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Tests/OntMigrationTests/CredentialModelTests.swift Tests/OntMigrationTests/CredentialJWTTests.swift
cp docs/*-coverage.json "$run_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run_dir"
cmp docs/go-api.json "$run_dir/go-api.json"
cmp docs/go-tests.json "$run_dir/go-tests.json"
cp "$ONT_CREDENTIAL_MODEL_RECORDS" .tools/swift-credential-models.json
cp "$ONT_CREDENTIAL_JWT_RECORDS" .tools/swift-credential-jwt.json
printf 'Credential codec increment verified; fresh results: %s\n' "$run_dir"
