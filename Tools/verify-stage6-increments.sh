#!/bin/bash
# Current native-contract increments only; does not accept the complete phase.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidmodels -verify ../../Tests/OntMigrationTests/Fixtures/ontid-models.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./globalparams -verify ../../Tests/OntMigrationTests/Fixtures/global-parameters.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativeadmin -verify ../../Tests/OntMigrationTests/Fixtures/native-administration.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./base64 -verify ../../Tests/OntMigrationTests/Fixtures/base64.json
run_dir="$(mktemp -d "$root/.tools/native-increments.XXXXXX")"
export ONT_ONTID_MODEL_RECORDS="$run_dir/swift-models.json"
export ONT_GLOBAL_PARAMETER_RECORDS="$run_dir/swift-global-parameters.json"
export ONT_NATIVE_ADMIN_RECORDS="$run_dir/swift-native-administration.json"
export ONT_BASE64_RECORDS="$run_dir/swift-base64.json"
bash Tools/verify-ontid-operations.sh
"${ONT_SWIFT:-swift}" test --filter 'globalParameter|nativeAuthorization|nativeContractConstants|nativeAdministration|base64'
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidmodels -verify-swift "$ONT_ONTID_MODEL_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./globalparams -verify-swift "$ONT_GLOBAL_PARAMETER_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativeadmin -verify-swift "$ONT_NATIVE_ADMIN_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./base64 -verify-swift "$ONT_BASE64_RECORDS"
cp "$ONT_ONTID_MODEL_RECORDS" .tools/swift-ontid-models.json
cp "$ONT_GLOBAL_PARAMETER_RECORDS" .tools/swift-global-parameters.json
cp "$ONT_NATIVE_ADMIN_RECORDS" .tools/swift-native-administration.json
cp "$ONT_BASE64_RECORDS" .tools/swift-base64.json
printf 'Native contract increments verified; fresh outputs: %s\n' "$run_dir"
