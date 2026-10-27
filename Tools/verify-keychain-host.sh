#!/bin/bash
# Real simulator Keychain evidence; never replace this with unhosted SwiftPM tests.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-keychain-host.sh SIMULATOR_UDID}"
if [[ "${ONT_STAGE9_HOSTED:-0}" == 1 ]]; then export ONT_STAGE8_HOSTED=1; fi
if [[ "${ONT_STAGE8_HOSTED:-0}" == 1 ]]; then export ONT_STAGE7_HOSTED=1; fi
if [[ "${ONT_STAGE7_HOSTED:-0}" == 1 ]]; then export ONT_STAGE6_HOSTED=1; fi
if [[ "${ONT_STAGE6_HOSTED:-0}" == 1 ]]; then export ONT_STAGE5_HOSTED=1; fi
mkdir -p .tools
run_dir="$(mktemp -d "$root/.tools/keychain-host.XXXXXX")"
xcrun simctl list devices available -j > "$run_dir/devices.json"
state="$(python3 - "$run_dir/devices.json" "$udid" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
matches=[d for runtime,devices in data['devices'].items() if '.iOS-' in runtime for d in devices if d['udid']==sys.argv[2] and d['isAvailable']]
assert len(matches)==1, 'Provide one available iOS Simulator UDID'
print(matches[0]['state'])
PY
)"
started=false
server_pid=""
ws_server_pid=""
layer2_peer_pid=""
cleanup() {
    if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi
    if [[ -n "$ws_server_pid" ]]; then kill "$ws_server_pid" 2>/dev/null || true; wait "$ws_server_pid" 2>/dev/null || true; fi
    if [[ -n "$layer2_peer_pid" ]]; then kill "$layer2_peer_pid" 2>/dev/null || true; wait "$layer2_peer_pid" 2>/dev/null || true; fi
    if [[ "$started" == true ]]; then xcrun simctl shutdown "$udid" || true; fi
}
trap cleanup EXIT
if [[ "$state" != Booted ]]; then
    xcrun simctl boot "$udid"
    started=true
fi
if [[ "${ONT_STAGE5_HOSTED:-0}" == 1 ]]; then
    python3 Tools/http-test-server.py --ready-file "$run_dir/http-ready.json" > "$run_dir/http-server.log" 2>&1 &
    server_pid=$!
    for attempt in {1..50}; do
        if [[ -f "$run_dir/http-ready.json" ]]; then break; fi
        kill -0 "$server_pid"
        sleep 0.1
    done
    export ONT_HTTP_TEST_URL="$(python3 - "$run_dir/http-ready.json" <<'PY_URL'
import json,sys
from urllib.parse import urlparse
url=json.load(open(sys.argv[1]))['url']
assert urlparse(url).hostname=='127.0.0.1'
print(url)
PY_URL
)"
fi
if [[ "${ONT_STAGE7_HOSTED:-0}" == 1 ]]; then
    Tools/go-env.sh -C Tools/GoFixtures build -mod=readonly -o "$run_dir/ws-peer" ./websocket
    "$run_dir/ws-peer" -serve-ready "$run_dir/ws-ready" > "$run_dir/ws-server.log" 2>&1 &
    ws_server_pid=$!
    for attempt in {1..50}; do
        if [[ -s "$run_dir/ws-ready" ]]; then break; fi
        kill -0 "$ws_server_pid"
        sleep 0.1
    done
    export ONT_WEBSOCKET_LOOPBACK_URL="$(python3 - "$run_dir/ws-ready" <<'PY_WS'
import sys
from urllib.parse import urlparse
url=open(sys.argv[1]).read()
p=urlparse(url)
assert p.scheme=='ws' and p.hostname=='127.0.0.1' and p.port>0
print(url)
PY_WS
)"
fi
if [[ "${ONT_STAGE9_HOSTED:-0}" == 1 ]]; then
    Tools/go-env.sh -C Tools/GoFixtures build -mod=readonly -o "$run_dir/layer2-peer" ./layer2models
    "$run_dir/layer2-peer" -serve-ready "$run_dir/layer2-ready.json" -models "$root/Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-models.json" -proofs "$root/Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json" > "$run_dir/layer2-peer.log" 2>&1 &
    layer2_peer_pid=$!
    for attempt in {1..100}; do
        [[ -s "$run_dir/layer2-ready.json" ]] && break
        kill -0 "$layer2_peer_pid"
        sleep 0.1
    done
    layer2_url() {
        python3 - "$run_dir/layer2-ready.json" "$1" <<'PY_L2'
import json,sys
from urllib.parse import urlparse
value=json.load(open(sys.argv[1]))[sys.argv[2]]
p=urlparse(value);assert p.hostname=='127.0.0.1' and p.scheme in ['http','ws'] and p.port>0
print(value)
PY_L2
    }
    export ONT_LAYER2_HTTP_LOOPBACK_URL="$(layer2_url httpURL)"
    export ONT_LAYER2_WEBSOCKET_LOOPBACK_URL="$(layer2_url webSocketURL)"
fi
ruby Tools/KeychainHost/generate-project.rb
xcodebuild -project .tools/KeychainHostProject/KeychainHost.xcodeproj -scheme KeychainHost \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath .tools/KeychainHostDerivedData \
    -resultBundlePath "$run_dir/Result.xcresult" -parallel-testing-enabled NO -collect-test-diagnostics never test
set --
if [[ "${ONT_STAGE4_HOSTED:-0}" == 1 ]]; then set -- --stage4; fi
if [[ "${ONT_STAGE5_HOSTED:-0}" == 1 ]]; then set -- --stage4 --stage5; fi
if [[ "${ONT_STAGE6_HOSTED:-0}" == 1 ]]; then set -- --stage4 --stage5 --stage6; fi
if [[ "${ONT_STAGE7_HOSTED:-0}" == 1 ]]; then set -- --stage4 --stage5 --stage6 --stage7; fi
if [[ "${ONT_STAGE8_HOSTED:-0}" == 1 ]]; then set -- --stage4 --stage5 --stage6 --stage7 --stage8; fi
if [[ "${ONT_STAGE9_HOSTED:-0}" == 1 ]]; then set -- --stage4 --stage5 --stage6 --stage7 --stage8 --stage9; fi
python3 Tools/check-keychain-result.py "$@" --result "$run_dir/Result.xcresult" \
    --host .tools/KeychainHostDerivedData/Build/Products/Debug-iphonesimulator/KeychainHost.app \
    --output "$run_dir/verified.json" --udid "$udid"
# The stable evidence file is written only after all actual-result checks pass.
cp "$run_dir/verified.json" .tools/keychain-host-verified.json
