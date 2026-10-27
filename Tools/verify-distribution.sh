#!/bin/bash
# Source snapshot/material/relocation gate; no publishing or live-chain actions.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/distribution.XXXXXX")"
echo "Distribution gate: $run"
python3 Tools/check-distribution-materials.py --output "$run/materials.json"
python3 Tools/create-source-archive.py --output "$run/first.tar.gz"
python3 Tools/create-source-archive.py --output "$run/second.tar.gz"
cmp "$run/first.tar.gz" "$run/second.tar.gz"
python3 Tools/check-source-archive.py --archive "$run/first.tar.gz" --destination "$run/unpacked" --output "$run/archive.json"
snapshot="$run/unpacked/ont-sdk"
python3 "$snapshot/Tools/check-distribution-materials.py" > "$run/unpacked-materials.log" 2>&1
swift_bin="${ONT_SWIFT:-$(xcrun -f swift)}"
for item in 'root:.:OntExamples:ont-sdk' 'extra:Packages/ont-crypto-extra:OntCryptoExtraExamples:ont-crypto-extra' 'layer2:Packages/ont-layer2:OntLayer2Examples:ont-layer2'; do
    IFS=: read -r label relative target package_name <<< "$item"
    "$swift_bin" package --package-path "$snapshot/$relative" dump-package > "$run/manifest-$label.json"
    "$swift_bin" build --package-path "$snapshot/$relative" --scratch-path "$run/build-$label" \
        --only-use-versions-from-resolved-file --target "$target" > "$run/build-$label.log" 2>&1 || {
        tail -60 "$run/build-$label.log"; exit 1;
    }
done
python3 - "$run" <<'PY'
import hashlib,json,sys
from pathlib import Path
root=Path.cwd();run=Path(sys.argv[1]);snapshot=run/'unpacked/ont-sdk'
for label,name in [('root','ont-sdk'),('extra','ont-crypto-extra'),('layer2','ont-layer2')]:
    manifest=json.loads((run/f'manifest-{label}.json').read_text())
    assert manifest['name']==name and manifest['toolsVersion']['_version']=='6.1.0'
    assert manifest['swiftLanguageVersions']==['6']
    assert any(p['platformName']=='ios' and p['version']=='16.0' for p in manifest['platforms'])
    log=(run/f'build-{label}.log').read_text()
    assert 'Build complete!' in log or ('Build of target:' in log and 'complete!' in log)
    assert 'error:' not in log.lower()
    if label!='root':
        local=[Path(d['fileSystem'][0]['path']) for d in manifest['dependencies'] if 'fileSystem' in d]
        assert local==[snapshot.resolve()]
index=json.loads((snapshot/'SOURCE-MANIFEST.json').read_text())['files']
for p,row in index.items():
    assert hashlib.sha256((root/p).read_bytes()).hexdigest()==row['sha256'],f'Source changed: {p}'
    assert hashlib.sha256((snapshot/p).read_bytes()).hexdigest()==row['sha256'],f'Unpacked source changed during build: {p}'
record=json.loads((run/'archive.json').read_text())
record.update({'status':'reproducible source/materials and three relocated macOS example builds passed; final release pending',
    'run':str(run),'actuallyBuilt':['OntExamples','OntCryptoExtraExamples','OntLayer2Examples'],
    'materialCount':16,'sourceSHA256':{p:r['sha256'] for p,r in index.items()},
    'evidenceSHA256':{str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(run.glob('*.log'))},
    'boundary':'Current Xcode macOS, fresh scratch builds using dependency cache; examples not executed; no iOS16 runtime, device, node or publication claim.'})
(root/'.tools/distribution-verified.json').write_text(json.dumps(record,indent=2)+'\n')
print('Two archives byte-identical; all three relocated Package examples actually built')
PY
echo "Distribution gate passed: $run"
