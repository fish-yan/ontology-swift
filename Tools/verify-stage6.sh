#!/bin/bash
# Complete current-toolchain stages 0-6 gate; release environments remain separate.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage6.sh SIMULATOR_UDID}"
export ONT_STAGE6_HOSTED=1
export ONT_ONTID_QUERY_RECORDS="$root/.tools/swift-ontid-queries.json"
export ONT_ONTID_OPERATION_RECORDS="$root/.tools/swift-ontid-operations.json"
export ONT_ONTID_GROUP_RECORDS="$root/.tools/swift-ontid-groups.json"
export ONT_ONTID_SERVICE_RECORDS="$root/.tools/swift-ontid-services.json"
export ONT_ONTID_MODEL_RECORDS="$root/.tools/swift-ontid-models.json"
export ONT_GLOBAL_PARAMETER_RECORDS="$root/.tools/swift-global-parameters.json"
export ONT_NATIVE_ADMIN_RECORDS="$root/.tools/swift-native-administration.json"
export ONT_BASE64_RECORDS="$root/.tools/swift-base64.json"
bash Tools/verify-stage5.sh "$udid"
bash Tools/verify-stage6-increments.sh
python3 Tools/check-stage6.py --udid "$udid" --output .tools/stage6-local-verified.json
