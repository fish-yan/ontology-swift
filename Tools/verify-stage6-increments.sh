#!/bin/bash
# Current native-contract increments only; does not accept the complete phase.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidmodels -verify ../../Tests/OntMigrationTests/Fixtures/ontid-models.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./globalparams -verify ../../Tests/OntMigrationTests/Fixtures/global-parameters.json
run_dir="$(mktemp -d "$root/.tools/native-increments.XXXXXX")"
export ONT_ONTID_MODEL_RECORDS="$run_dir/swift-models.json"
export ONT_GLOBAL_PARAMETER_RECORDS="$run_dir/swift-global-parameters.json"
bash Tools/verify-ontid-operations.sh
"${ONT_SWIFT:-swift}" test --filter globalParameter
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidmodels -verify-swift "$ONT_ONTID_MODEL_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./globalparams -verify-swift "$ONT_GLOBAL_PARAMETER_RECORDS"
cp "$ONT_ONTID_MODEL_RECORDS" .tools/swift-ontid-models.json
cp "$ONT_GLOBAL_PARAMETER_RECORDS" .tools/swift-global-parameters.json
printf 'Native contract increments verified; fresh outputs: %s\n' "$run_dir"
