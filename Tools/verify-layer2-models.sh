#!/bin/bash
# Layer2 model/query/SDK increment; Swift protocol replay uses injected peers.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
python3 Tools/check-baseline.py
python3 Tools/check-package-locks.py
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./layer2models -verify ../../Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-models.json
run="$(mktemp -d "$root/.tools/layer2-models.XXXXXX")"
export ONT_LAYER2_MODEL_RECORDS="$run/swift-models.json"
"${ONT_SWIFT:-swift}" test --package-path Packages/ont-layer2 --filter 'layer2Models|layer2Header|layer2Storage|layer2SDK|layer2Queries|layer2ProofResponse' 2>&1 | tee "$run/swift-tests.log"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./layer2models -verify ../../Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-models.json -swift "$ONT_LAYER2_MODEL_RECORDS"
"${ONT_SWIFT:-swift}" format lint --strict --recursive Packages/ont-layer2/Sources Packages/ont-layer2/Tests
python3 - "$run" <<'PY'
import json,re,sys
from pathlib import Path
folder=Path(sys.argv[1]);log=(folder/'swift-tests.log').read_text()
assert len(re.findall(r'Test layer2\w+\(\) passed after',log))==6
assert 'with 6 tests' in log and not re.search(r'Test .* failed|Test .* skipped',log)
records=json.loads((folder/'swift-models.json').read_text())
assert {k:len(v) for k,v in records.items()}=={'headers':186,'blocks':183,'storageKeys':21,'responses':12,'requests':9}
print('Six actual tests and all 411 fresh model/key/request results verified')
PY
cp docs/*-coverage.json "$run/"
Tools/go-env.sh run Tools/GoInventory/main.go -source ../ontology-go-sdk -output "$run"
cmp docs/go-api.json "$run/go-api.json"
cmp docs/go-tests.json "$run/go-tests.json"
cp "$ONT_LAYER2_MODEL_RECORDS" .tools/swift-layer2-models.json
printf 'Layer2 model increment verified; fresh results: %s\n' "$run"
