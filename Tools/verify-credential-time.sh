#!/bin/bash
# Phase 8 time increment; not signature verification or phase acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialtime -verify ../../Tests/OntMigrationTests/Fixtures/credential-time.json
run_dir="$(mktemp -d "$root/.tools/credential-time.XXXXXX")"
export ONT_CREDENTIAL_TIME_RECORDS="$run_dir/swift-time.json"
"${ONT_SWIFT:-swift}" test --filter credentialTime 2>&1 | tee "$run_dir/swift-tests.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialtime -verify ../../Tests/OntMigrationTests/Fixtures/credential-time.json -swift "$ONT_CREDENTIAL_TIME_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Tests/OntMigrationTests/CredentialTimeTests.swift
cp "$ONT_CREDENTIAL_TIME_RECORDS" .tools/swift-credential-time.json
printf 'Credential time increment verified; fresh results: %s\n' "$run_dir"
