#!/bin/bash
# Local-only HTTP / VM service increment; no blockchain node or real assets.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
case "${1:-}" in
    ""|--after-stage4) ;;
    *) echo "Usage: $0 [--after-stage4]" >&2; exit 2 ;;
esac
mkdir -p .tools
run_dir="$(mktemp -d "$root/.tools/http-client.XXXXXX")"
python3 Tools/http-test-server.py --ready-file "$run_dir/ready.json" > "$run_dir/server.log" 2>&1 &
server_pid=$!
cleanup() { kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; }
trap cleanup EXIT
for attempt in {1..50}; do
    if [[ -f "$run_dir/ready.json" ]]; then break; fi
    kill -0 "$server_pid"
    sleep 0.1
done
export ONT_HTTP_TEST_URL="$(python3 - "$run_dir/ready.json" <<'PY'
import json,sys
from urllib.parse import urlparse
url=json.load(open(sys.argv[1]))['url']
assert urlparse(url).hostname=='127.0.0.1'
print(url)
PY
)"
export ONT_HTTP_PROTOCOL_RECORDS="$root/.tools/swift-http-protocol.json"
export ONT_OEP4_RECORDS="$root/.tools/swift-oep4.json"
export ONT_NATIVE_TOKEN_RECORDS="$root/.tools/swift-native-tokens.json"
export ONT_NATIVE_QUERY_RECORDS="$root/.tools/swift-native-queries.json"
export ONT_VM_CONTRACT_RECORDS="$root/.tools/swift-vm-contracts.json"
export ONT_NODE_CLIENT_RECORDS="$root/.tools/swift-node-client.json"
export ONT_HTTP_WIRE_RECORDS="$root/.tools/swift-http-wire.json"
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./httpwire -verify ../../Tests/OntMigrationTests/Fixtures/http-wire.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nodeclient -verify ../../Tests/OntMigrationTests/Fixtures/node-client.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./vmcontracts -verify ../../Tests/OntMigrationTests/Fixtures/vm-contracts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativecontracts -verify ../../Tests/OntMigrationTests/Fixtures/native-contracts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./oep4contracts -verify ../../Tests/OntMigrationTests/Fixtures/oep4-contracts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./httpprotocol -verify ../../Tests/OntMigrationTests/Fixtures/http-protocol.json
swift_bin="${ONT_SWIFT:-swift}"
if [[ "${1:-}" == "--after-stage4" ]]; then
    "$swift_bin" test --filter urlSessionTransportExercisesActualLoopbackHTTP
else
    "$swift_bin" test
    "$swift_bin" test --package-path Packages/ont-crypto-extra
fi
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./httpwire -verify-swift ../../.tools/swift-http-wire.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nodeclient -verify-swift ../../.tools/swift-node-client.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./vmcontracts -verify-swift ../../.tools/swift-vm-contracts.json
python3 - <<'PY_NATIVE'
import json
from pathlib import Path
payload = {
    'transactions': json.loads(Path('.tools/swift-native-tokens.json').read_text()),
    'queries': json.loads(Path('.tools/swift-native-queries.json').read_text()),
}
Path('.tools/swift-native-contracts.json').write_text(json.dumps(payload) + '\n')
PY_NATIVE
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./nativecontracts -verify-swift ../../.tools/swift-native-contracts.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./oep4contracts -verify-swift ../../.tools/swift-oep4.json
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./httpprotocol -verify-swift ../../.tools/swift-http-protocol.json
"$swift_bin" format lint --strict --recursive Sources Tests/OntMigrationTests
if [[ "${1:-}" == "--after-stage4" ]]; then exit 0; fi
xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build
(
    cd Packages/ont-crypto-extra
    xcodebuild -scheme ont-crypto-extra -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/ExtraDerivedData CODE_SIGNING_ALLOWED=NO build
)
