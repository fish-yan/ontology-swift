#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/source-audit.XXXXXX")"
python3 Tools/check-baseline.py
Tools/go-env.sh run Tools/GoSourceAudit/main.go -source ../ontology-go-sdk -output "$run/go-source-audit.json"
cmp docs/go-source-audit.json "$run/go-source-audit.json"
# Embedded ProtectedKey/ScryptParam are outside the SDK's own AST. Resolve the
# exact pinned module even on a fresh checkout before checking its source hash.
Tools/go-env.sh -C Tools/GoFixtures mod download -json github.com/ontio/ontology-crypto@v1.2.2 > "$run/crypto-module.json"
Tools/go-env.sh -C Tools/GoFixtures mod download -json github.com/ontio/ontology@v1.18.0-go-sdk > "$run/ontology-module.json"
Tools/go-env.sh -C Tools/GoFixtures mod download -json github.com/tendermint/iavl@v0.14.0 > "$run/iavl-module.json"
python3 Tools/check-source-audit.py 2>&1 | tee "$run/traceability.log"
printf 'Source traceability inventory verified; final semantic audit still open; run: %s\n' "$run"
