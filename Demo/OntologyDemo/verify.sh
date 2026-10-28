#!/bin/bash
# Current-runtime Demo verification. No production RPC, assets or account updates.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/demo-run.XXXXXX")"
xcrun simctl list devices available -j > "$run/devices-before.json"
udid="${1:-}"
if [[ -z "$udid" ]]; then
    udid="$(python3 - "$run/devices-before.json" <<'PY'
import json,sys
j=json.load(open(sys.argv[1]));items=[d for r,ds in j['devices'].items() if '.iOS-' in r for d in ds if d['isAvailable']]
items.sort(key=lambda d:d['state']!='Booted');assert items;print(items[0]['udid'])
PY
)"
fi
state="$(python3 - "$run/devices-before.json" "$udid" <<'PY'
import json,sys
items=[d for r,ds in json.load(open(sys.argv[1]))['devices'].items() if '.iOS-' in r for d in ds if d['udid']==sys.argv[2] and d['isAvailable']]
assert len(items)==1;print(items[0]['state'])
PY
)"
started=false
peer_pid=""
export ONT_DEMO_TEST_NAMESPACE="$(python3 -c 'import uuid;print(uuid.uuid4())')"
cleanup() {
    # Simulator-only app hook additionally validates the exact .tests.UUID service.
    python3 - "$udid" "$ONT_DEMO_TEST_NAMESPACE" "$run" <<'PY' || true
import json,os,subprocess,sys,time
from pathlib import Path
udid,namespace,folder=sys.argv[1:];out=Path(folder);bundle='org.ontsdk.demo.ontologydemo'
r=subprocess.run(['xcrun','simctl','get_app_container',udid,bundle,'data'],capture_output=True,text=True)
if r.returncode:raise SystemExit(0)
container=Path(r.stdout.strip());marker=container/'Documents/uitest-cleanup.json'
env=dict(os.environ,SIMCTL_CHILD_ONT_DEMO_TEST_NAMESPACE=namespace)
with (out/'cleanup-launch.log').open('w') as f:subprocess.run(['xcrun','simctl','launch','--terminate-running-process',udid,bundle,'--ui-testing','--cleanup-test-wallet'],env=env,stdout=f,stderr=subprocess.STDOUT,check=True)
deadline=time.monotonic()+20
while True:
 if marker.exists():
  j=json.loads(marker.read_text())
  if j.get('namespace')==namespace and j.get('removed') is True:
   (out/'cleanup.json').write_text(json.dumps(j));break
 if time.monotonic()>deadline:raise RuntimeError('test namespace cleanup did not complete')
 time.sleep(.2)
subprocess.run(['xcrun','simctl','terminate',udid,bundle],capture_output=True)
PY
    if [[ -n "$peer_pid" ]]; then kill "$peer_pid" 2>/dev/null || true; wait "$peer_pid" 2>/dev/null || true; fi
    if [[ "$started" == true ]]; then xcrun simctl shutdown "$udid" || true; fi
}
trap cleanup EXIT
if [[ "$state" != Booted ]]; then
    xcrun simctl boot "$udid"
    started=true
fi
xcrun simctl bootstatus "$udid" -b > "$run/boot.log" 2>&1
Tools/go-env.sh -C Tools/GoFixtures build -mod=readonly -o "$run/peer" ./demorpc > "$run/peer-build.log" 2>&1
"$run/peer" -ready "$run/peer-ready.json" -records "$run/peer-records.json" > "$run/peer.log" 2>&1 &
peer_pid=$!
for attempt in {1..100}; do
    [[ -s "$run/peer-ready.json" ]] && break
    kill -0 "$peer_pid"
    sleep 0.1
done
export ONT_DEMO_TEST_RPC_URL="$(python3 - "$run/peer-ready.json" <<'PY'
import json,sys
from urllib.parse import urlsplit
value=json.load(open(sys.argv[1]))['url'];p=urlsplit(value);assert p.hostname=='127.0.0.1' and p.scheme=='http';print(value)
PY
)"
ruby Demo/OntologyDemo/generate-project.rb "$run/Project" > "$run/project.log"
python3 - "$run" <<'PY'
from pathlib import Path
import hashlib,json,sys
paths=[p for base in ['Demo/OntologyDemo','Sources','Tools/GoFixtures/demorpc'] for p in Path(base).rglob('*') if p.is_file() and not any(x in p.parts for x in ['xcuserdata','__pycache__'])]
(root:=Path(sys.argv[1])/'source.json').write_text(json.dumps({str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},indent=2))
PY
xcodebuild -project "$run/Project/OntologyDemo.xcodeproj" -scheme OntologyDemo \
    -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath .tools/OntologyDemoTestDerivedData -resultBundlePath "$run/Result.xcresult" \
    -parallel-testing-enabled NO -collect-test-diagnostics never test > "$run/xcodebuild.log" 2>&1 || { tail -100 "$run/xcodebuild.log"; exit 1; }
xcrun xcresulttool get test-results summary --path "$run/Result.xcresult" > "$run/summary.json"
python3 - "$run" "$udid" <<'PY'
from pathlib import Path
import hashlib,json,re,sys
folder=Path(sys.argv[1]);j=json.load(open(folder/'summary.json'));assert j['passedTests']==14 and j['failedTests']==0 and j['skippedTests']==0 and j['expectedFailures']==0 and not j['runtimeWarnings'],j
source=json.load(open(folder/'source.json'));assert all(Path(p).is_file() and hashlib.sha256(Path(p).read_bytes()).hexdigest()==h for p,h in source.items())
m=json.load(open(folder/'peer-records.json'));assert m['broadcasts']==m['goVerifiedTransactions']==2 and m['forbiddenBroadcasts']==0 and m['balances']>=2 and m['decimals']>=2 and m['hashQueries']>=2 and m['ontidQueries']>=2 and m['registrations']==1 and m['registrationPreExecutes']>=1,m
assert not re.search(r'/Demo/OntologyDemo/[^\n]*\.swift:\d+(?::\d+)?: warning:',(folder/'xcodebuild.log').read_text())
(folder/'verified-before-cleanup.json').write_text(json.dumps({'status':'14 actual Demo tests passed; cleanup pending','run':str(folder),'simulator':sys.argv[2],'summary':j,'peer':m,'sourceSHA256':source},indent=2)+'\n')
print('Demo:13 business tests and1 full UI flow passed; Go verified2 explicit test broadcasts (1 transfer and1 ONT ID registration),0 premature broadcasts')
PY
cleanup
trap - EXIT
xcrun simctl list devices available -j > "$run/devices-after.json"
python3 - "$run" "$udid" "$state" <<'PY'
import json,sys
from pathlib import Path
folder=Path(sys.argv[1]);j=json.load(open(folder/'verified-before-cleanup.json'));cleanup=json.load(open(folder/'cleanup.json'));assert cleanup['removed']
items=[d for ds in json.load(open(folder/'devices-after.json'))['devices'].values() for d in ds if d['udid']==sys.argv[2]];assert len(items)==1 and items[0]['state']==sys.argv[3]
j.update(status='Demo integration and UI verified on current iOS Simulator',cleanup=cleanup,originalAndRestoredSimulatorState=sys.argv[3],boundary='App deployment iOS16; current runtime only. No real blockchain submission, physical-device result or actual iOS16 execution claim.')
(folder/'verified.json').write_text(json.dumps(j,indent=2)+'\n');Path('.tools/demo-verified.json').write_text(json.dumps(j,indent=2)+'\n')
print('Test Keychain namespace cleaned; simulator state restored; evidence:',folder)
PY
