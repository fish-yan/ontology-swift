#!/bin/bash
# Phase 6 increment only: no node access, no phase or release acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidqueries -verify ../../Tests/OntMigrationTests/Fixtures/ontid-queries.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidoperations -verify ../../Tests/OntMigrationTests/Fixtures/ontid-operations.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidgroups -verify ../../Tests/OntMigrationTests/Fixtures/ontid-groups.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidservices -verify ../../Tests/OntMigrationTests/Fixtures/ontid-services.json
run_dir="$(mktemp -d "$root/.tools/ontid-operations.XXXXXX")"
export ONT_ONTID_QUERY_RECORDS="$run_dir/swift-queries.json"
export ONT_ONTID_OPERATION_RECORDS="$run_dir/swift-operations.json"
export ONT_ONTID_GROUP_RECORDS="$run_dir/swift-groups.json"
export ONT_ONTID_SERVICE_RECORDS="$run_dir/swift-services.json"
"${ONT_SWIFT:-swift}" test --filter 'ontID|node|typedNodeQueries'
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-crypto-extra --filter signedPreExecutionPreservesP224AndSM2ProvidersWithoutRedecodingKeys
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidqueries -verify-swift "$ONT_ONTID_QUERY_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidoperations -verify-swift "$ONT_ONTID_OPERATION_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidgroups -verify-swift "$ONT_ONTID_GROUP_RECORDS"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidservices -verify-swift "$ONT_ONTID_SERVICE_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Sources Tests/OntMigrationTests
"${ONT_SWIFT:-swift}" format lint --strict Packages/ont-crypto-extra/Tests/OntCryptoExtraTests/SignedPreExecutionTests.swift
cp docs/*-coverage.json "$run_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run_dir"
cmp docs/go-api.json "$run_dir/go-api.json"
cmp docs/go-tests.json "$run_dir/go-tests.json"
cp "$ONT_ONTID_QUERY_RECORDS" .tools/swift-ontid-queries.json
cp "$ONT_ONTID_OPERATION_RECORDS" .tools/swift-ontid-operations.json
cp "$ONT_ONTID_GROUP_RECORDS" .tools/swift-ontid-groups.json
cp "$ONT_ONTID_SERVICE_RECORDS" .tools/swift-ontid-services.json
printf 'ONT ID increment verified; fresh outputs: %s\n' "$run_dir"
