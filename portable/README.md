# OpenMarks desktop pilot · 0.5.5-dev

This is a small desktop test application for Linux and Windows. It uses the OpenMarks Rust worker for all bookmark writes. Python and Tk provide the window. The Mac target is used to rehearse the same storage calls. Use the regular OpenMarks Mac ZIP for everyday development testing.

**Use synthetic data only.** Choose encryption for a new library or keep a disposable plaintext library. The experimental storage code hasn't had an independent security review. The Mac app stores its normal profile separately.

## Run the separate Apple silicon trial

The main Mac app is the recommended Mac test build. The optional **OpenMarks-Pilot-Mac-0.5.5-dev.zip** lets you test the other desktop interface on the same computer. Extract it and open the contained OpenMarks folder in Terminal. Use Python 3.10 or later with Tk, SQLite 3.38 or later and Python cryptography with Argon2id support. Run `python3 -B check.py` for a disposable trial and `python3 -B OpenMarks.py` for the interface. A development binary may be blocked on another Mac. Build it locally from source if needed.

## Protect a library

Select **New library**. Choose **Yes** and enter a unique passphrase twice. Keep it separately. A forgotten passphrase can't be reset. Choose a private local directory. The app creates a new subfolder and uses Library.omlock for its encrypted working file. Preferences.json records the library ID and revision. Keep the folder together. The desktop pilot doesn't use a browser, WebDAV server or keychain for this operation.

For an existing plaintext library, quit any other writer. Choose **Recover**, select the closed folder and confirm its ID and revision. Enable protection for the new copy. Verify the contents after reopening it. Both the original library and any earlier unencrypted backups stay readable.

Choose **Lock** or use **Ctrl+L** after closing the editor. Open the folder again to unlock. Locking closes the current session, clears the list, location and search, and releases the pilot's references to the keys and records. It doesn't erase process or operating system memory. There's no automatic idle lock. Keep control of the device while a library is open.

**Export JSON writes plaintext.** A protected library needs an additional confirmation. Choose **Backup** to keep an encrypted copy instead. Export only to a new file. Portable settings travel in encrypted backups. JSON only contains the seven library tables.

## Build from## Build from the complete source directory

Run from the root containing Cargo.toml. Use Python 3.10 or newer with SQLite 3.38 or newer, Tk 8.6, Rust with edition 2024 support, Cargo and a C linker. Builds run offline after the prerequisites are installed. Choose a new output filename for each run.

### Debian 13 x86-64

Use a matching Rust toolchain, build-essential, libsqlite3-dev, sqlite3, libssl-dev, python3, python3-tk and python3-yaml. For encryption and protected tests, install Python cryptography with Argon2id support before going offline. The Mac tests used version 46.0.5. Plain libraries still work without it.

~~~sh
cargo test --locked --offline
cargo build --locked --offline
python3 tests/test_store.py
python3 tests/test_exit.py
python3 -B tests/test_protected_pilot.py
python3 portable/build.py --output target/OpenMarks-Debian-trial.zip
~~~

Extract the ZIP. From the extracted OpenMarks folder run these commands.

~~~sh
chmod u+x ./openmarks
python3 -B check.py
python3 -B OpenMarks.py
~~~

### Windows x64

Use the MSVC Rust toolchain with C++ Build Tools, a Python installation with Tk and a local copy of the x64 DLL from the [official SQLite downloads](https://www.sqlite.org/download.html). Verify the download before use. Install Python cryptography with Argon2id support for encryption. The build copies the supplied DLL beside the Rust executable. Windows uses BCrypt for the SHA-256 digest.

~~~powershell
py -3 .\portable\build.py --sqlite "C:\Tools\sqlite3.dll" --output .\target\OpenMarks-Windows-trial.zip
Expand-Archive -LiteralPath .\target\OpenMarks-Windows-trial.zip -DestinationPath .\target\WinTrial
Set-Location .\target\WinTrial\OpenMarks
py -3 -B .\check.py
py -3 -B .\OpenMarks.py
~~~

A successful build runs the controller checks against the extracted package. It doesn't test a real desktop session. To run the window test from the source root in a desktop session, pass the extracted application directory to `python3 -B tests/pilot_window.py /path/to/OpenMarks`. The independent recovery folder runs without Rust or Tk. Its optional encrypted reader needs Python cryptography with Argon2id support.

## Try a test library

1. Choose **New library**. Select a private parent folder. A separate OpenMarks folder appears there. Keep that entire folder. Return to it using **Open** on subsequent launches.
2. Add a URL twice, with different notes and collections. Search by title, tag or note. Mark a favorite, archive a bookmark and restore one from Trash. Lists show 100 rows at a time. Search covers the full selected view.
3. Choose **Backup** and select a different local folder. The app verifies the first backup, then attempts a new verified generation after each save in this session. Disconnect the backup folder and check the local save message. Reopen the library to verify the latest change. Choose **Backup** to reconnect. The destination isn't remembered across sessions.
4. Use **Export JSON** to create a full archive. **Recover** accepts a closed profile, a verified generation, an encrypted backup or a full archive. Check the identity and revision before continuing. Recovery always creates a new folder. Stored attachments, original source, Trash and deletion markers stay in the database. The protected pilot preserves portable profiles and saved searches. Edit them on the Mac. A plaintext recovery into the pilot omits these settings.
5. Close the pilot. Use the separate Recovery tools on a copy of the library folder. Confirm the final note, both original URLs and file hashes. Restore Library.json into a fresh library on the other machine and repeat the comparison.

## Exchange an encrypted backup with a Mac

1. On the Mac, save an encrypted recovery copy. On the pilot choose **Recover**, then **No** to select a file. Choose a backup ending in .omlock. Enter its passphrase. Compare the displayed library ID and revision with your trusted record. Cancel if the source is wrong.
2. Confirm a new destination. The pilot retains the source passphrase and salt. Its working library stays encrypted. Make a test edit and choose **Backup**. This creates a separate .omlock file. Later saves create additional files during the session. There is no automatic pruning in this pilot. Monitor free space.
3. On the Mac choose **Profiles & sync → Protection → Check backup**. Select the pilot's new file. A higher revision means there are more recorded changes on that branch. It doesn't prove that the other branch contains all your changes. Restore into a separate empty library to inspect the records.

The documented [OMLOCK01 format](../storage/Encryption.md) is also described in the extracted package under Recovery/Encryption.md. The pilot uses Python cryptography's [key derivation functions](https://cryptography.io/en/46.0.5/hazmat/primitives/key-derivation-functions/) and [AES-GCM](https://cryptography.io/en/46.0.5/hazmat/primitives/aead/). The Rust worker receives the archive and edits over pipes and operates in memory. The clear marker, file lengths, timestamps and backup names can reveal metadata. Files have a 256 MiB encrypted size limit. The full archive is processed on each save. Leave memory and disk space for multiple copies.

The pilot checks the previous file digest and writes verified temporary ciphertext before replacing the local file. It uses a cooperative writer lock. Use one local writer. Use a filesystem that supports locking and hard links for new files. A disconnected or replaced backup destination can leave the last verified backup behind the working copy. Save locally, reconnect deliberately and compare revisions. A matching marker can't prove that an external program hasn't rolled back both files. Keep a separate trusted record of the last revision.

Only explicit browser opening leaves the app. This pilot doesn't implement pairing, provider sync, drag and drop, automatic site checks or attachment editing. It hasn't qualified as a native Debian or Windows release. Use a separate backup folder. A folder watched by another program can change independently.
