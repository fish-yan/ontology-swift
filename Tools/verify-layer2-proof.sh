#!/bin/bash
# Phase 9 proof increment; no database, live-node trust or release acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./layer2proof -verify ../../Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json
python3 - <<'PY'
import json,hashlib
from pathlib import Path
metadata=json.loads(Path('Packages/ont-layer2/ThirdParty/IAVL/UPSTREAM.json').read_text())
assert metadata['version']=='v0.14.0' and metadata['license']=='Apache-2.0'
base=Path('.tools/gopath/pkg/mod/github.com/tendermint/iavl@v0.14.0')
for name,digest in metadata['sourceFiles'].items():
    assert hashlib.sha256((base/name).read_bytes()).hexdigest()==digest,name
assert (base/'LICENSE').read_bytes()==Path('Packages/ont-layer2/ThirdParty/IAVL/LICENSE').read_bytes()
print('Pinned IAVL verifier source and full Apache license checked')
PY
run="$(mktemp -d "$root/.tools/layer2-proof.XXXXXX")"
export ONT_LAYER2_PROOF_RECORDS="$run/swift-proofs.json"
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-layer2 --filter 'layer2ProofWireAnd|layer2ProofRejectsTruncation|layer2ProofRequiresExplicitRoot' 2>&1 | tee "$run/swift-tests.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./layer2proof -verify ../../Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json -swift "$ONT_LAYER2_PROOF_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Packages/ont-layer2/Sources Packages/ont-layer2/Tests
python3 - "$run" <<'PY'
import json,re,sys
from pathlib import Path
folder=Path(sys.argv[1]);log=(folder/'swift-tests.log').read_text()
assert len(re.findall(r'Test layer2Proof\w+\(\) passed after',log))==3
assert 'with 3 tests' in log and not re.search(r'Test .* failed|Test .* skipped',log)
records=json.loads((folder/'swift-proofs.json').read_text());assert len(records)==339
assert sum(r['accepted'] for r in records)==141
print('Three actual tests, 339 fresh wire/decision records, no skipped tests')
PY
cp docs/*-coverage.json "$run/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run"
cmp docs/go-api.json "$run/go-api.json"
cmp docs/go-tests.json "$run/go-tests.json"
cp "$ONT_LAYER2_PROOF_RECORDS" .tools/swift-layer2-proof.json
printf 'Layer2 proof increment verified; fresh results: %s\n' "$run"
