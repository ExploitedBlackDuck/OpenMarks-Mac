# Recover OpenMarks without the app

These tools work on local copies. Keep the entire tool folder outside the app. Keep a backup separately. The tools contain no personal bookmarks. The optional Trial folder contains synthetic examples.

## First steps

1. Quit OpenMarks. If the app is gone, leave the retained profile untouched. Copy its entire directory to private local storage. Keep every SQLite sidecar with its database, including any files ending in -journal, -wal or -shm. On the Mac, use Finder → Go → Go to Folder and paste ~/Library/Application Support/OffByDefault/OpenMarks-Development. The desktop pilot uses the library folder you chose.
2. Keep the originals. Do the recovery using a copy of the directory on a local disk. Use a new private destination outside the source. A provider placeholder may need downloading before the offline trial.
3. Install Python 3.10 or newer with SQLite 3.38 or newer. For encrypted files, also prepare Python cryptography with Argon2id support before going offline. The tested version was 46.0.5. Keep the passphrase separate. You don't need an OpenMarks installation, an account or a network connection to run recovery.
4. Open a terminal in this tool folder. Use one set of commands below. The first command only inspects. Compare the ID and revision with a trusted record. An old backup can have perfectly valid checksums. If the working profile is newer, recover that profile first.

## macOS and Linux

Replace the example source path and choose a new output folder. Quote names with spaces.

~~~sh
python3 -B recover.py "/path/to/copied profile"
python3 -B recover.py "/path/to/copied profile" --output "/path/to/new recovery"
~~~

## Windows

From PowerShell, use an installed Python launcher. The optional PowerShell wrapper accepts literal paths with spaces.

~~~powershell
py -3 -B -X utf8 .\recover.py "D:\Copied profile"
py -3 -B -X utf8 .\recover.py "D:\Copied profile" --output "D:\New recovery"
.\Recover.ps1 -Source "D:\Copied profile" -OutputDirectory "D:\Another recovery"
~~~

If a script policy blocks the wrapper, use the Python commands. There's no need to change a security policy.

## What to choose

| Available source | Select | What to expect |
| --- | --- | --- |
| Unencrypted working profile | The folder containing Library.sqlite and any sidecars | Reads the retained database, including committed edits newer than a backup. SQLite handles interrupted writes in a temporary copy. |
| Protected working profile | The folder containing Library.omlock and Preferences.json | Enter your exact passphrase at the prompt. A renamed standalone working file needs --local. |
| Completed plaintext generation | The revision folder containing library.sqlite, SHA256SUMS and COMPLETE | Checks the manifest before and after reading. Portable profile settings aren't in these copies. |
| Encrypted backup | The backup .omlock file | Recovers the archived revision, profiles and saved searches. Keep the backup filename distinct from Library.omlock. |
| Full OpenMarks JSON | The JSON archive | Validates the seven tables and file hashes. Partial exports, mobile files and sync packets aren't full backups. |

To enforce a known minimum, add --expect-library "YOUR-ID" --min-revision 42 to the Python command. PowerShell uses -LibraryId "YOUR-ID" -MinimumRevision 42. Replace both example values. A newer revision may exist on another device. These checks can't identify a missing edit without a trusted revision or recover information that no longer exists.

## Inspect the output

Wait for a success message and the COMPLETE file. The output is **unencrypted**, even for protected input. Keep it private. Don't place the recovered folder inside a live library.

- Open Bookmarks.html in a local browser. Use Find for keywords. Active, archived and trashed entries appear separately. Only opening an external address should contact a website.
- Library.json contains the complete schema 1 archive. Restore only into a new empty library. On a Mac use the full JSON restore option. Confirm the record counts, latest note and attached files before relying on it.
- Attachments.json maps the original metadata to numbered files in Attachments. Names such as 000001.bin are intentional. Check the type before opening anything. No stored filename is used as an output path.
- Profiles.json appears when preferences were available. Import it into the matching library through Profiles & sync → Protection → Import settings. Device paths, pairing codes and credentials stay behind.
- Report.json gives counts, library ID and revision. SHA256SUMS records file hashes. COMPLETE holds the hash of that manifest. Checksums help detect changes. They can't prove who created a copy.

The quick export has a 256 MiB input limit for JSON and encrypted files. Recovery may require several times the data size in free memory. Plain profile recovery also uses a temporary database copy. A failed check leaves the source alone. If a retained profile is damaged, keep it intact and try another independently verified revision in a fresh folder.

## Try the separate test kit

Only the example kit includes verify_trial.py and the synthetic libraries. Its public test passphrase is **synthetic checkpoint only**. Don't use it for your files. In the Trial folder run one of these commands.

~~~sh
python3 -B verify_trial.py
python3 -B verify_trial.py --protected
~~~

~~~powershell
.\Recover.ps1 -TestKit -IncludeProtected
~~~

The plain examples use one library at revisions 1 and 2. Look for the final offline edit in the second note. The protected examples use a different test library. The test compares every table and checks file content. A passing run applies only to that computer.

Technical references include [SQLite rollback journals](https://www.sqlite.org/lockingv3.html), [SQLite WAL handling](https://sqlite.org/wal.html) and the included Encryption.md.
