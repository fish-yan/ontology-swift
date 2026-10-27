#!/bin/bash
# Compile consumers only; examples are not automatically executed or shipped.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p .tools
run="$(mktemp -d "$root/.tools/examples.XXXXXX")"
python3 Tools/check-package-locks.py
for entry in '.:OntExamples' 'Packages/ont-crypto-extra:OntCryptoExtraExamples' 'Packages/ont-layer2:OntLayer2Examples'; do
    path="${entry%:*}"
    target="${entry#*:}"
    xcrun swift build --package-path "$path" --target "$target" > "$run/$target.log" 2>&1 || { tail -80 "$run/$target.log"; exit 1; }
done
sdk_path="$(xcrun --sdk iphonesimulator --show-sdk-path)"
for entry in '.:OntExamples' 'Packages/ont-crypto-extra:OntCryptoExtraExamples' 'Packages/ont-layer2:OntLayer2Examples'; do
    path="${entry%:*}"
    target="${entry#*:}"
    xcrun swift build --package-path "$path" --scratch-path "$run/ios-$target" --target "$target" --triple arm64-apple-ios16.0-simulator --sdk "$sdk_path" > "$run/$target-iOS.log" 2>&1 || { tail -80 "$run/$target-iOS.log"; exit 1; }
done
xcrun swift format lint --strict --recursive Examples Packages/ont-crypto-extra/Examples Packages/ont-layer2/Examples
python3 - "$run" <<'PY'
import json,re,sys,hashlib
from pathlib import Path
folder=Path(sys.argv[1]);targets=['OntExamples','OntCryptoExtraExamples','OntLayer2Examples']
for target in targets:
 for suffix in ['', '-iOS']:
  text=(folder/(target+suffix+'.log')).read_text()
  assert 'Build complete!' in text,target+suffix
  assert not re.search(r'/(?:Examples|Sources)/[^\n]*\.swift:\d+(?::\d+)?: warning:',text),target+suffix
files=[*Path('Examples').glob('*.swift'),*Path('Packages/ont-crypto-extra/Examples').glob('*.swift'),*Path('Packages/ont-layer2/Examples').glob('*.swift')]
Path('.tools/examples-verified.json').write_text(json.dumps({'status':'three consumer targets compiled; no example executed','run':str(folder.resolve()),'targets':targets,'destinations':['current macOS','arm64-apple-ios16.0-simulator'],'sourceSHA256':{str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in files},'scope':'Current Xcode macOS and iOS16 simulator deployment compilation; no actual iOS16 runtime, physical device or Swift6.1 environment claim'},indent=2)+'\n')
print('Compiled 3 consumer example targets for macOS and iOS16 simulator deployment, no own warnings, no network or wallet execution')
PY
