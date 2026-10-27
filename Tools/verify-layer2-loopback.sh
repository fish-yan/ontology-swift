#!/bin/bash
# Actual Foundation transports against an owned Go loopback peer.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/layer2-loopback.XXXXXX")"
peer_pid=""
cleanup() {
    if [[ -n "$peer_pid" ]]; then kill "$peer_pid" 2>/dev/null || true; wait "$peer_pid" 2>/dev/null || true; fi
}
trap cleanup EXIT INT TERM
Tools/go-env.sh -C Tools/GoFixtures build -mod=readonly -o "$run/peer" ./layer2models
"$run/peer" -serve-ready "$run/ready.json" -models "$root/Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-models.json" -proofs "$root/Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json" > "$run/peer.log" 2>&1 &
peer_pid=$!
for attempt in {1..100}; do
    [[ -s "$run/ready.json" ]] && break
    kill -0 "$peer_pid"
    sleep 0.1
done
read_urls() {
    python3 - "$run/ready.json" "$1" <<'PY'
import json,sys
from urllib.parse import urlparse
value=json.load(open(sys.argv[1]))[sys.argv[2]]
p=urlparse(value);assert p.hostname=='127.0.0.1' and p.scheme in ['http','ws'] and p.port>0
print(value)
PY
}
export ONT_LAYER2_HTTP_LOOPBACK_URL="$(read_urls httpURL)"
export ONT_LAYER2_WEBSOCKET_LOOPBACK_URL="$(read_urls webSocketURL)"
xcrun swift test --package-path Packages/ont-layer2 --filter layer2Foundation > "$run/swift-tests.log" 2>&1 || { tail -80 "$run/swift-tests.log"; exit 1; }
python3 Tools/check-layer2-loopback.py --run "$run" --output .tools/layer2-loopback-verified.json
