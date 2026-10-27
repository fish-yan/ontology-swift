#!/bin/bash
# Complete current-toolchain technical gate. Final release requirements stay open.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-stage9.sh SIMULATOR_UDID}"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/stage9-gate.XXXXXX")"
python3 Tools/check-stage9.py --udid "$udid" --gate "$run" --start
echo "Phase 9 technical gate: $run"
bash Tools/verify-source-audit.sh > "$run/source-audit.log" 2>&1 || { tail -80 "$run/source-audit.log"; exit 1; }
unset ONT_STAGE9_HOSTED
bash Tools/verify-stage8.sh "$udid" > "$run/stages0-8.log" 2>&1 || { tail -80 "$run/stages0-8.log"; exit 1; }
cp .tools/stage8-local-verified.json "$run/stage8-verified.json"
for increment in proof models loopback; do
    echo "Running Layer2 $increment gate"
    bash "Tools/verify-layer2-$increment.sh" > "$run/$increment.log" 2>&1 || { tail -80 "$run/$increment.log"; exit 1; }
done
cp .tools/layer2-loopback-verified.json "$run/native-loopback.json"
echo 'Building complete optional Layer2 iOS target'
(cd Packages/ont-layer2 && xcodebuild -scheme ont-layer2 -destination 'generic/platform=iOS Simulator' -derivedDataPath ../../.tools/Layer2DerivedData CODE_SIGNING_ALLOWED=NO build) > "$run/ios-build.log" 2>&1 || { tail -80 "$run/ios-build.log"; exit 1; }
echo 'Compiling all three consumer example targets'
bash Tools/verify-examples.sh > "$run/examples.log" 2>&1 || { tail -80 "$run/examples.log"; exit 1; }
echo 'Running all 180 hosted iOS tests'
ONT_STAGE9_HOSTED=1 bash Tools/verify-keychain-host.sh "$udid" > "$run/hosted.log" 2>&1 || { tail -80 "$run/hosted.log"; exit 1; }
python3 Tools/check-stage9.py --udid "$udid" --gate "$run" --output .tools/stage9-local-verified.json
