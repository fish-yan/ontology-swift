#!/bin/bash
# Phase 8 conversion increment; retained JWS is not proof of authenticity.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialconversion -verify ../../Tests/OntMigrationTests/Fixtures/credential-conversion.json
run_dir="$(mktemp -d "$root/.tools/credential-conversion.XXXXXX")"
export ONT_CREDENTIAL_CONVERSION_RECORDS="$run_dir/swift-conversions.json"
"${ONT_SWIFT:-swift}" test --filter credentialConversion 2>&1 | tee "$run_dir/swift-tests.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./credentialconversion -verify ../../Tests/OntMigrationTests/Fixtures/credential-conversion.json -swift "$ONT_CREDENTIAL_CONVERSION_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources/OntCredentials
"${ONT_SWIFT:-swift}" format lint --strict Tests/OntMigrationTests/CredentialConversionTests.swift
cp "$ONT_CREDENTIAL_CONVERSION_RECORDS" .tools/swift-credential-conversions.json
printf 'Credential conversion increment verified; fresh results: %s\n' "$run_dir"
