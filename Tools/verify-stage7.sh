#!/bin/bash
# Full current-toolchain phase 7 gate, with real App-hosted network and Keychain.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage7.sh SIMULATOR_UDID}"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/stage7-gate.XXXXXX")"
python3 Tools/check-stage7.py --udid "$udid" --gate "$run" --start
echo "Phase 7 full gate: $run"
echo 'Running complete stages 0-6'
# Their historical hosted gates require their own exact case sets.
unset ONT_STAGE7_HOSTED
bash Tools/verify-stage6.sh "$udid" > "$run/stages0-6.log" 2>&1 || { tail -80 "$run/stages0-6.log"; exit 1; }
cp .tools/stage6-local-verified.json "$run/stage6-verified.json"
echo 'Running native WebSocket and fresh Go reverse verification'
bash Tools/verify-websocket-requests.sh > "$run/websocket.log" 2>&1 || { tail -80 "$run/websocket.log"; exit 1; }
echo 'Running full hosted iOS prior + WebSocket cases'
ONT_STAGE7_HOSTED=1 bash Tools/verify-keychain-host.sh "$udid" > "$run/hosted.log" 2>&1 || { tail -80 "$run/hosted.log"; exit 1; }
python3 Tools/check-stage7.py --udid "$udid" --gate "$run" --output .tools/stage7-local-verified.json
