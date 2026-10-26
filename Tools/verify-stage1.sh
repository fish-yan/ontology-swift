#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
bash Tools/verify-stage0.sh
audit_dir="$(mktemp -d "$root/.tools/stage1-inventory.XXXXXX")"
trap 'rm -rf "$audit_dir"' EXIT
cp docs/*-coverage.json "$audit_dir/"
Tools/go-env.sh run Tools/GoInventory/main.go -output "$audit_dir"
cmp docs/go-api.json "$audit_dir/go-api.json"
cmp docs/go-tests.json "$audit_dir/go-tests.json"
python3 - <<'PY'
import json
from pathlib import Path
entries = json.loads(Path('docs/go-api.json').read_text())
core = [entry for entry in entries if entry['stage'] == 1]
assert core and all(entry['status'] == 'implemented' for entry in core), 'Unmapped foundational declaration'
assert all(entry.get('swiftAPI') and entry.get('test') for entry in core), 'Missing API evidence pointer'
print(f'Phase 1 mapping reconciled against Go AST: {len(core)} declarations; remaining phases stay pending')
PY
swift_bin="${ONT_SWIFT:-swift}"
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
