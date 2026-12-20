# OpenMarks encrypted files, version 1

This document describes the implementation in 0.5.2-dev. Keep a copy of the independent reader and a known-good backup outside the app. The format is experimental. It hasn’t had an independent cryptographic review.

## File layout

All lengths below are bytes. The preamble has a fixed size. There are no file-controlled work factors.

| Offset | Length | Meaning |
| --- | --- | --- |
| 0 | 8 | ASCII `OMLOCK01` |
| 8 | 16 | Random library salt |
| 24 | 12 | Fresh GCM nonce for each seal |
| 36 | Variable | Encrypted payload |
| End minus 16 | 16 | Authentication tag |

1. Encode the exact passphrase as UTF-8. Preserve case, whitespace and Unicode representation. OpenMarks requires at least 12 characters when creating a passphrase.
2. Use Argon2id version 19 with the 16-byte salt, 65,536 KiB memory, three iterations, four lanes and a 32-byte result.
3. Use HKDF-SHA256 with that result as input key material, the library salt, and the ASCII string `OpenMarks/1/` followed by the purpose. Request 32 bytes.
4. Use AES-256-GCM with the stored nonce. Authenticate the entire first 24 bytes as additional data. Reject any authentication failure. Never process unauthenticated plaintext.

| Purpose | Content after authentication |
| --- | --- |
| `local` | One UTF-8 JSON settings object, one line feed, then a complete schema 1 JSON archive. |
| `backup` | One portable settings object with profiles and searches, one line feed, then the archive. Browser pairing codes and device paths aren’t portable. |
| `sync` | The JSON sync packet with editable bookmark fields and deletion markers. The optional `openmarks-links-2` packet adds reviewed attachments and page text as Base64 bytes with SHA-256 digests. The default `openmarks-links-1` omits files. Both omit original sources, visits, profiles and local preferences. |
| `baseline` | Local JSON comparison record mapping bookmark IDs to last-verified row hashes. A missing or damaged comparison record may require manual review. |

The salt follows the library into backups and sync. Separate conversions with the same passphrase create different keys. Start a second machine by restoring the original encrypted backup. Check the library ID and revision before accepting a recovery. Tamper detection alone can’t identify an old valid copy. The local recovery marker can flag a stale revision if the marker itself survives.

## Independent recovery

With Python 3 and the tested cryptography 46.0.5 package available, work from a private directory with copies of the originals. Use one command according to the file type. Each output path must be new.

```sh
python3 read_encrypted.py example.omlock restored.json --settings portable.json
python3 read_encrypted.py Library.omlock local.json --purpose local
python3 read_encrypted.py OpenMarks.sync.omlock links.json --purpose sync
```

Enter the passphrase at the terminal prompt. Check the decrypted file before using it. For a full archive, verify the library ID, revision, record counts, notes, tags and SHA-256 hashes of decoded attachment content. The settings and recovered outputs are **plaintext**. Keep them private. Only the first two modes above recover a complete archive.

## Boundaries

The working file and encrypted backups have a 256 MiB limit after serialization. The sync file limit is 32 MiB. Attachments use hexadecimal encoding in the archive. SQLite processes the protected library in memory. Saves reserialize and seal the entire archive. This can take substantial memory. The app checks the working file’s digest before replacement and verifies the bytes it wrote.

The running process and WebKit can hold plaintext, as can operating system memory, crash reports, clipboard contents, saved attachments and Quick Look caches. File names, sizes, the library ID, revision and file activity may remain visible. Earlier plain copies, browser messages, local browser exports and previous provider versions need separate handling. OpenMarks doesn’t securely erase old storage blocks. The app doesn’t escrow keys, recover a forgotten passphrase, or provide key rotation.

The implementation is in [Protection.swift](../mac/Protection.swift), [Sync.swift](../mac/Sync.swift) and [read_encrypted.py](read_encrypted.py). The format test uses the standalone Python reader on an encrypted synthetic backup created by the Mac shell. The reader independently checks authentication and the test recomputes the hashes for the stored file, site icon and snapshot.
