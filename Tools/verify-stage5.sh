#!/bin/bash
# One complete current-toolchain gate, including real hosted iOS HTTP and Keychain.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage5.sh SIMULATOR_UDID}"
export ONT_STAGE5_HOSTED=1
export ONT_HTTP_PROTOCOL_RECORDS="$root/.tools/swift-http-protocol.json"
export ONT_OEP4_RECORDS="$root/.tools/swift-oep4.json"
export ONT_NATIVE_TOKEN_RECORDS="$root/.tools/swift-native-tokens.json"
export ONT_NATIVE_QUERY_RECORDS="$root/.tools/swift-native-queries.json"
export ONT_VM_CONTRACT_RECORDS="$root/.tools/swift-vm-contracts.json"
export ONT_NODE_CLIENT_RECORDS="$root/.tools/swift-node-client.json"
export ONT_HTTP_WIRE_RECORDS="$root/.tools/swift-http-wire.json"
bash Tools/verify-stage4.sh "$udid"
bash Tools/verify-http-clients.sh --after-stage4
python3 Tools/check-stage5.py --udid "$udid" --output .tools/stage5-local-verified.json
