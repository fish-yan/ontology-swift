#!/bin/bash
# Real simulator Keychain evidence; never replace this with unhosted SwiftPM tests.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
udid="${1:?Usage: bash Tools/verify-keychain-host.sh SIMULATOR_UDID}"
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
cleanup() {
    if [[ "$started" == true ]]; then xcrun simctl shutdown "$udid" || true; fi
}
trap cleanup EXIT
if [[ "$state" != Booted ]]; then
    xcrun simctl boot "$udid"
    started=true
fi
ruby Tools/KeychainHost/generate-project.rb
xcodebuild -project .tools/KeychainHostProject/KeychainHost.xcodeproj -scheme KeychainHost \
    -destination "platform=iOS Simulator,id=$udid" -derivedDataPath .tools/KeychainHostDerivedData \
    -resultBundlePath "$run_dir/Result.xcresult" -parallel-testing-enabled NO -collect-test-diagnostics never test
set --
if [[ "${ONT_STAGE4_HOSTED:-0}" == 1 ]]; then set -- --stage4; fi
python3 Tools/check-keychain-result.py "$@" --result "$run_dir/Result.xcresult" \
    --host .tools/KeychainHostDerivedData/Build/Products/Debug-iphonesimulator/KeychainHost.app \
    --output "$run_dir/verified.json" --udid "$udid"
# The stable evidence file is written only after all actual-result checks pass.
cp "$run_dir/verified.json" .tools/keychain-host-verified.json
