"""Validate package declarations and every resolved revision against the baseline."""
import json
import os
import subprocess
from pathlib import Path


def validate(manifest, pins, expected, direct, local_root):
    if manifest.get('swiftLanguageVersions') != ['6']:
        raise ValueError('Swift 6 language mode is required')
    platforms = {p['platformName']: p['version'] for p in manifest['platforms']}
    if platforms.get('ios') != '16.0':
        raise ValueError('iOS minimum must remain 16.0')
    if manifest['toolsVersion']['_version'] != '6.1.0':
        raise ValueError('Swift tools minimum must remain 6.1')
    declared = {}
    local = []
    for dependency in manifest['dependencies']:
        if 'fileSystem' in dependency:
            local.extend(dependency['fileSystem'])
            continue
        for item in dependency['sourceControl']:
            declared[item['identity']] = item
    if set(declared) != set(direct):
        raise ValueError('Unexpected direct dependency set')
    for identity in direct:
        item = declared[identity]
        if item['requirement'] != {'exact': [expected[identity]['state']['version']]}:
            raise ValueError('Dependency must use baseline exact version: ' + identity)
        if item['location']['remote'][0]['urlString'] != expected[identity]['location']:
            raise ValueError('Dependency source changed: ' + identity)
    if local_root is None:
        if local:
            raise ValueError('Root package must not depend on local extension packages')
    elif len(local) != 1 or Path(local[0]['path']).resolve() != local_root:
        raise ValueError('Extension must depend only on the root package')
    actual = {p['identity']: p for p in pins}
    if len(actual) != len(pins) or set(actual) != set(expected):
        raise ValueError('Unexpected or duplicate lockfile dependency set')
    for identity, entry in expected.items():
        for field in ['kind', 'location', 'state']:
            if actual[identity][field] != entry[field]:
                raise ValueError(f'Lockfile differs from baseline: {identity}.{field}')


def main():
    root = Path(__file__).resolve().parent.parent
    baseline = json.loads((root/'docs/baseline.json').read_text())
    base = {p['identity']: p for p in baseline['swiftDependencies']}
    extra = baseline['additionalDependency']
    extra_pins = {**base, 'openssl-package': {
        'identity': 'openssl-package', 'kind': 'remoteSourceControl',
        'location': extra['url'], 'state': {'version': extra['version'], 'revision': extra['revision']},
    }}
    swift = os.environ.get('ONT_SWIFT', 'swift')
    for relative, expected, direct, local_root in [
        ('.', base, list(base), None),
        ('Packages/ont-crypto-extra', extra_pins, ['openssl-package'], root),
        ('Packages/ont-layer2', base, [], root),
    ]:
        path = root/relative
        manifest = json.loads(subprocess.check_output([swift, 'package', '--package-path', str(path), 'dump-package'], text=True))
        pins = json.loads((path/'Package.resolved').read_text())['pins']
        validate(manifest, pins, expected, direct, local_root)
    print('Three package manifests and all dependency revisions match the pinned baseline')


if __name__ == '__main__':
    main()
