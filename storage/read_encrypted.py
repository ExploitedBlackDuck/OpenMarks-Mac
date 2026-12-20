"""Independent OMLOCK01 recovery. Requires Python and cryptography with Argon2id."""
from argparse import ArgumentParser
import getpass
import json
import os
from pathlib import Path
from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def recover(raw, password, purpose='backup'):
    if raw[:8] != b'OMLOCK01' or not 52 <= len(raw) <= 256*1024*1024:
        raise ValueError('Unexpected encrypted file')
    salt = raw[8:24]
    master = Argon2id(salt=salt, length=32, iterations=3, lanes=4, memory_cost=65536).derive(
        password.encode('utf-8'))
    key = HKDF(algorithm=SHA256(), length=32, salt=salt,
               info=b'OpenMarks/1/' + purpose.encode('ascii')).derive(master)
    decoded = AESGCM(key).decrypt(raw[24:36], raw[36:], raw[:24])
    if purpose == 'sync':
        return decoded, {}
    settings, document = decoded.split(b'\n', 1)
    obj = json.loads(document)
    if obj['format'] != 'openmarks' or obj['version'] != 1:
        raise ValueError('Unsupported archive')
    return document, json.loads(settings)


if __name__ == '__main__':
    parser = ArgumentParser(description='Recover an unencrypted copy into a new file.')
    parser.add_argument('encrypted', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--purpose', choices=['local', 'backup', 'sync'], default='backup')
    parser.add_argument('--settings', type=Path, help='Optional new plaintext settings file')
    args = parser.parse_args()
    os.umask(0o077)
    result, settings = recover(args.encrypted.read_bytes(), getpass.getpass(), args.purpose)
    with args.output.open('xb') as stream:
        stream.write(result)
    if args.settings:
        with args.settings.open('x', encoding='utf-8') as stream:
            json.dump(settings, stream, indent=2)
    print('Recovered plaintext. Keep this copy private.')
