# OpenMarks Mobile and Reader · 0.5.6-dev

## Try editing before using your own files

Extract the files. Open **OpenMarks-Mobile.html** in a browser that supports Web Crypto for local files. Choose **Demo.omedit** and use the public test passphrase **OpenMarks demo 2026**. Search for Git. Edit a bookmark, save it, then choose **Save a copy**. Unlock the downloaded file to check the change. Only try the demo in an empty test library. All eleven links in this example start as new bookmarks.

For your own test, use **Profiles & sync → Profiles → Edit on a phone or tablet** on your Mac. Review the selection. Use a separate passphrase of 12 or more characters. Every checked active link includes its title, address, collection, tags, private notes, description, favorite and reading status. Attachment bytes, page text, visit history, original sources and library keys stay behind.

### Save and return edits

- Tap a card to edit it. Use one tag per line. You can keep two notes about the same address. Set the status to Archived to take a link out of Active. To retrieve a trashed bookmark, filter by Trash, edit the card and select Restore.
- Save before switching apps or opening a website. Hiding the page locks it and clears unfinished forms. The editor keeps one encrypted working copy if device storage permits. The browser may clear that copy. **In memory only** means you must export before closing. **Forget** clears the local copy. Save a file separately before changing collections.
- **Save a copy** creates an encrypted .omedit file. Check it in Files or Downloads. Transfer it to your Mac. Choose **Profiles & sync → Inbox → Review mobile edits**. Leave a row unchecked to keep the Mac version. Check a row to accept the entire mobile version. Resolve both-sided edits carefully. Apply only the selected changes and export again for the next round. No automatic mobile sync runs.
- New phone collections can be reviewed in any library. A Mac selection is tied to its original library. Omitted records have no effect. Deleted originals stay deleted. The Mac checks the selected changes against the library revision and makes a checkpoint before writing. Use complete backups separately.

### Native shares

The source ZIP includes the native projects. The HTML editor alone can't register a share extension. The Apple targets were built unsigned. Native sharing still needs device tests.

On iPhone and iPad, share one URL from Safari. Choose **Save to OpenMarks** and check the full address. The shared inbox holds up to 100 URLs in files with complete iOS file protection. These files are outside the mobile passphrase envelope. In the app, choose **Edit bookmarks and shared links**, unlock a copy or create one and review pending entries. Saving a link to device storage removes its pending item. Dismiss a link to discard it.

On Android, choose OpenMarks when sharing text containing one HTTP or HTTPS link. Review and save it in the editor. Pending Android shares are memory-only. Save before leaving the app. The Android project is a source preview. No APK has been built or tested.

### Mobile file format

The editor uses the same compact JWE parameters described below with type **application/vnd.openmarks.mobile+json**. JSON format **openmarks-mobile-1** contains name, library and entries. Each exported entry includes the editable fields, an ID, a Boolean Trash flag and a SHA-256 comparison value named base. The Mac hashes the editable projection with sorted JSON keys, without slash escaping and with base omitted. New entries use a mobile- prefix and UUID, without base. Unchanged records are skipped. Different edits on the same ID require review. IDs and comparison values don't authenticate a sender. Review only files you trust.

## Read-only copies

The reader opens an encrypted, read-only copy of a selection from OpenMarks for Mac. It doesn’t need a server or an account. Opening a link is a separate action. Changes made on the Mac after export stay on the Mac until you export again.

### Try the read-only sample

1. Extract the Reader download. Keep the HTML file and the example together for convenience.
2. Open `OpenMarks-Reader.html` in a browser that supports Web Crypto from local files. Choose `Demo.omread` and enter the public sample passphrase `OpenMarks demo 2026`. The sample contains 11 public test links. Never use the sample passphrase for your own data.
3. Search for `Git`, choose a collection or expand a bookmark to see its address and tags. Select **Open website** only if you want to visit that site.
4. Choose **Lock**. The browser also locks the copy when the document becomes hidden. Clear the search or switch collections to see other links while unlocked.

A file preview may show only the markup. Open the extracted HTML in a browser. Use a trusted local copy. Don’t send the file to an online viewer or enter a library passphrase on a website. If a browser doesn’t support the required local APIs, use a supported environment or the native build.

## Export a selection from the Mac

In **Profiles & sync → Profiles**, choose or name a profile, select collections and review each link. Uncheck anything you want to leave behind. Expand **Encrypted copy for phone or tablet**. Tags, notes and saved page text start off. Enable only the fields you need. Each link includes its title, full address and collection path. Check query strings carefully.

Choose **Save encrypted reader file**. Set a unique reader passphrase of at least 12 characters. The exporter rejects the passphrase of an unlocked encrypted library. Save the file with its `.omread` extension. OpenMarks verifies the encrypted result before saving and reads the bytes back from the destination. If you forget the reader passphrase, make a new copy from the original Mac library.

Transfer the encrypted file through storage you control. You can reopen it offline after it’s downloaded. A file provider can still reveal the filename, size and modification date. Closing a reader clears its displayed records. It can’t remove provider copies, browser history or operating system caches.

## iPhone and iPad development build

Open `reader/OpenMarksReader.xcodeproj` in the source archive. Choose the OpenMarksReader scheme. The app targets iOS and iPadOS 17 or later. For installation, set the same team for both targets. Assign a unique app ID and its .share extension ID. Configure the same registered App Group in both targets, Shared.entitlements and SharedInbox.swift. Use the development scheme for a device or Simulator with these capabilities. Neither build is distributed through the App Store or TestFlight.

Choose **Choose a reader file** to open a copy from Files. The app reads the selection and releases access. Search combines terms across fields. Select a bookmark to see its complete URL and any included notes or saved text. The app locks when it enters the background. Going to an external website may therefore require unlocking again.

Run `./reader/build.sh` from the source root to compile device and Simulator versions with the local Xcode SDK. Run the Mac regression suite in the main README for the exporter and independent JavaScript tests. Runtime tests on physical devices remain open.

## Android development build

Use the entire source archive. Open reader/android in Android Studio with JDK 17, Android SDK 35 and Gradle 8.10.2. The project uses Android Gradle Plugin 8.8.2. The app's preBuild task copies the shared editor from the parent reader directory. Use the debug build for a disposable test profile. The source sets a minimum API level of 30. No network or storage permission is requested. The picker supplies access to a single selected file. Test share delivery, browser opening, picker cancellation, background lock, rotation and cold start on a Pixel. The local Java checks only exercise the text parser and verify syntax and XML.

## Read-only file format and scope

A reader file is a single [JWE compact serialization](https://www.rfc-editor.org/rfc/rfc7516#section-7.1). The [password-based key wrapping](https://www.rfc-editor.org/rfc/rfc7518#section-4.8) uses PBES2-HS512+A256KW with 600,000 iterations and a fresh 16-byte salt input. The passphrase uses its exact UTF-8 bytes. A random 256-bit content key encrypts each copy with A256GCM. The reader requires the five protected header fields `alg`, `enc`, `p2c`, `p2s`, and `typ`. The type is `application/vnd.openmarks.reader+json`. Both readers reject unrecognized work factors before key derivation.

The decrypted JSON contains `format` set to `openmarks-reader-1`, a profile name in `name`, an ISO 8601 creation date in `created`, and an `entries` array. Rows contain `title`, `url` and `collection`. Optional fields are `tags`, `notes` and `page`. The page is the newest text snapshot whose saved address still matches the current URL. Duplicate URLs stay separate. The limits are 5,000 links, 8 MiB of serialized JSON and 12 MiB for the encrypted file.

The file leaves out Trash, archived bookmarks, attachment bytes, original sources, visit dates, library IDs, pairing codes, sync credentials and library keys. It can’t restore a complete library. Keep a verified `.omlock` backup separately. This development format hasn’t been independently audited.
