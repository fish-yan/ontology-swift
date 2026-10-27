#!/bin/bash
# Phase 7 request/transport/subscription/event/maintenance increments; not phase acceptance.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/websocket-requests.XXXXXX")"
peer_pid=""
cleanup() {
    if [[ -n "$peer_pid" ]]; then
        kill "$peer_pid" 2>/dev/null || true
        wait "$peer_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./websocket \
    -verify ../../Tests/OntMigrationTests/Fixtures/websocket.json > "$run/go-verify.log" 2>&1
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./websocketpush \
    -verify ../../Tests/OntMigrationTests/Fixtures/websocket-push.json > "$run/go-push-verify.log" 2>&1
Tools/go-env.sh -C Tools/GoFixtures build -mod=readonly -o "$run/peer" ./websocket
"$run/peer" -serve-ready "$run/ready" > "$run/peer.log" 2>&1 &
peer_pid=$!
for ((attempt=0; attempt<100; attempt++)); do
    [[ -s "$run/ready" ]] && break
    if ! kill -0 "$peer_pid" 2>/dev/null; then
        cat "$run/peer.log"
        exit 1
    fi
    sleep 0.1
done
[[ -s "$run/ready" ]] || { echo 'WebSocket peer did not start'; exit 1; }
export ONT_WEBSOCKET_LOOPBACK_URL="$(cat "$run/ready")"
export ONT_WEBSOCKET_MODELS_RECORDS="$run/swift-models.json"
export ONT_WEBSOCKET_WIRE_RECORDS="$run/swift-wires.json"
export ONT_WEBSOCKET_PUSH_RECORDS="$run/swift-pushes.json"
xcrun swift test --filter "${ONT_WEBSOCKET_TEST_FILTER:-webSocket}" > "$run/swift-tests.log" 2>&1 || {
    tail -80 "$run/swift-tests.log"
    exit 1
}
"$run/peer" -verify Tests/OntMigrationTests/Fixtures/websocket.json \
    -swift-models "$run/swift-models.json" -swift-wires "$run/swift-wires.json"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./websocketpush \
    -verify ../../Tests/OntMigrationTests/Fixtures/websocket-push.json -swift "$run/swift-pushes.json"
python3 - "$run/swift-tests.log" <<'PY'
from pathlib import Path
import re
import sys
import json

log = Path(sys.argv[1]).read_text()
expected = set()
for source in Path('Tests/OntMigrationTests').glob('WebSocket*Tests.swift'):
    expected.update(re.findall(r'func (webSocket\w+)\(', source.read_text()))
assert len(expected) >= 62, 'Missing WebSocket test cases'
assert len([name for name in expected if name.startswith('webSocketFoundation')]) >= 7, 'Missing real transport tests'
passed = set(re.findall(r'Test (webSocket\w+)\(\) passed after', log))
assert expected <= passed, f'WebSocket tests absent/disabled/failed: {expected - passed}'
result = {
    'status': 'WebSocket increments passed; full phase gate required separately',
    'run': str(Path(sys.argv[1]).parent.resolve()), 'actuallyPassed': sorted(expected),
    'foundationActuallyPassed': sorted(name for name in expected if name.startswith('webSocketFoundation')),
    'reportedTests': int(re.findall(r'Test run with (\d+) tests', log)[-1]),
    'skippedTests': re.findall(r'Test (\w+)\(\) skipped\.', log),
}
Path('.tools/websocket-increments-verified.json').write_text(json.dumps(result, indent=2)+'\n')
print(f'All {len(expected)} WebSocket tests actually executed and passed, including Foundation loopback tests')
PY
tail -1 "$run/go-verify.log"
tail -4 "$run/swift-tests.log"
echo "WebSocket increment validation logs: $run"
