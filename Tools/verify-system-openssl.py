"""Supplemental host-only probe; never substitutes for SwiftPM artifact validation."""
import ctypes
import json
import os
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parent.parent
prefix = Path(os.environ.get('OPENSSL_PREFIX', '/opt/homebrew/opt/openssl@3'))
subprocess.run([str(prefix/'bin/openssl'), 'version'], check=True)
library = root/'.tools/crypto-probe.dylib'
library.parent.mkdir(exist_ok=True)
support = root/'Packages/ont-crypto-extra/Tests/CryptoProbeSupport'
subprocess.run(['clang', '-shared', '-fPIC', '-Wall', '-Wextra', '-Werror', '-I', str(prefix/'include'), '-I', str(support/'include'), str(support/'probe.c'), '-L', str(prefix/'lib'), '-lcrypto', '-o', str(library)], check=True)
probe = ctypes.CDLL(str(library))
probe.ont_probe_verify.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
probe.ont_probe_sign.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
fixture = json.loads((root/'Tests/OntMigrationTests/Fixtures/compatibility.json').read_text())
groups = {'P-224': 'secp224r1', 'P-256': 'prime256v1', 'P-384': 'secp384r1', 'P-521': 'secp521r1', 'sm2p256v1': 'SM2'}
digests = {0: 'SHA224', 4: 'SHA3-224', 5: 'SHA3-256', 6: 'SHA3-384', 7: 'SHA3-512', 8: 'RIPEMD160', 9: 'SM3'}
records = []
for vector in fixture['crypto']:
    scheme = vector['scheme']
    if scheme not in digests:
        continue
    group = groups[vector['curve']].encode()
    digest = digests[scheme].encode()
    public = bytes.fromhex(vector['rawPublicKeyHex'])
    message = bytes.fromhex(vector['messageHex'])
    signature = bytes.fromhex(vector['signatureHex'])[2 if scheme == 9 else 1:]
    private = bytes.fromhex(vector['privateKeyHex'])
    if probe.ont_probe_verify(group, digest, public, len(public), message, len(message), signature, len(signature)) != 1:
        raise SystemExit('Go signature rejected: ' + vector['name'])
    changed = bytes([message[0] ^ 1]) + message[1:]
    if probe.ont_probe_verify(group, digest, public, len(public), changed, len(changed), signature, len(signature)) != 0:
        raise SystemExit('Tampered signature accepted: ' + vector['name'])
    output = ctypes.create_string_buffer(len(private)*2)
    if probe.ont_probe_sign(group, digest, private, len(private), public, len(public), message, len(message), output, len(private)*2) != 1:
        raise SystemExit('Signing failed: ' + vector['name'])
    vector['signatureHex'] = (bytes([9, 0] if scheme == 9 else [scheme]) + output.raw).hex()
    records.append(vector)
path = root/'.tools/system-openssl-signatures.json'
path.write_text(json.dumps(records))
subprocess.run([str(root/'Tools/go-env.sh'), '-C', str(root/'Tools/GoFixtures'), 'run', '-mod=readonly', '.', '-verify-group', 'extra', '-verify-swift', str(path)], check=True)
print('Supplemental host probe passed; official SwiftPM OpenSSL artifact is NOT validated.')
