#!/bin/bash
# Complete phase 8 current-toolchain gate; actual release environments remain pending.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage8.sh SIMULATOR_UDID}"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/stage8-gate.XXXXXX")"
python3 Tools/check-stage8.py --udid "$udid" --gate "$run" --start
echo "Phase 8 full gate: $run"
# Historical gates retain their original exact hosted case sets.
unset ONT_STAGE9_HOSTED ONT_STAGE8_HOSTED
bash Tools/verify-stage7.sh "$udid" > "$run/stages0-7.log" 2>&1 || { tail -80 "$run/stages0-7.log"; exit 1; }
cp .tools/stage7-local-verified.json "$run/stage7-verified.json"
for increment in codecs time conversion keys signing records; do
    echo "Running credential $increment and fresh Go reverse verification"
    bash "Tools/verify-credential-$increment.sh" > "$run/$increment.log" 2>&1 || { tail -80 "$run/$increment.log"; exit 1; }
done
echo 'Running 168 hosted iOS cases including all credential cases'
ONT_STAGE8_HOSTED=1 bash Tools/verify-keychain-host.sh "$udid" > "$run/hosted.log" 2>&1 || { tail -80 "$run/hosted.log"; exit 1; }
python3 Tools/check-stage8.py --udid "$udid" --gate "$run" --output .tools/stage8-local-verified.json
