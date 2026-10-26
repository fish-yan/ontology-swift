#!/bin/bash
# Phase 6 increment only. Does not accept the whole phase or access a live chain.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 Tools/check-baseline.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidqueries -verify ../../Tests/OntMigrationTests/Fixtures/ontid-queries.json
run_dir="$(mktemp -d "$root/.tools/ontid-query.XXXXXX")"
export ONT_ONTID_QUERY_RECORDS="$run_dir/swift-results.json"
"${ONT_SWIFT:-swift}" test --filter 'ontIDQuer'
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./ontidqueries -verify-swift "$ONT_ONTID_QUERY_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict Sources/OntContracts/ONTIDContract.swift Tests/OntMigrationTests/ONTIDQueryTests.swift
cp "$ONT_ONTID_QUERY_RECORDS" .tools/swift-ontid-queries.json
printf 'ONT ID query increment verified; fresh results: %s\n' "$ONT_ONTID_QUERY_RECORDS"
