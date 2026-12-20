# OpenMarks 0.5.24-dev for Apple silicon

0.5.24-dev · build 41

## Try OpenMarks in a separate window

1. Quit any older copy of OpenMarks. If you downloaded the Mac ZIP, double-click it in Finder to extract it. Open **OpenMarks.app**. Finder may hide the .app extension.
2. Choose **File → Open Demo Library** or press **Shift + Command + D**. An empty library also has an **Open demo library** button. Look for the **Demo library** banner in the new window.
3. Search for `rust borrowing` to find a note inside *The Rust Programming Language*. Clear the search and star *Python Documentation*. **Favorites** should go from 20 to 21. Try moving a bookmark to Trash and restoring it.
4. Choose **Close demo**. Open it again to return to the original 100 bookmarks, 20 favorites and 75 unread links. You can use **OpenMarks → Show OpenMarks in Finder** to locate the running copy.

The demo keeps edits, saved searches and view settings in memory. It has no file imports, exports, sync, attachments or automatic site checks. **Open website** opens the real URL in your browser. **Copy** uses your Mac clipboard.

## Use the main library

The main window saves changes. **Import 12 examples** lets you preview and add persistent examples to an empty library. Skip it if you're practicing a full restore. The separate pilot and recovery kits referenced below remain at version 0.5.5.

**Use test data for now.** This build targets macOS 26 or later on Apple silicon. It shares the local data directory with earlier standalone builds. Keep an independent full JSON export or a verified recovery copy before trying new features. The Mac app is ad hoc signed and hasn't been notarized. If macOS won't run the download, use the source build described in the README.

Open the sidebar and choose **Profiles & sync**. You’ll find six tabs. The separate **Organize** button opens the bookmark tools. Web checks, icon requests, the browser extension and automatic sync are optional. Your chosen folders might also be watched by file sync software.

## Check an encrypted backup on the Mac

Choose **Profiles & sync → Protection → Check backup**. Select a backup ending in .omlock and enter that backup's passphrase in the Mac prompt. Use a backup file from the recovery folder. The working file named Library.omlock and the mobile files serve different purposes.

**Try it without using personal data.** Extract OpenMarks-Recovery-0.5.5-dev.zip. Choose **Recovery → Trial → Backup.omlock** and enter the public test passphrase `synthetic checkpoint only`. The sample has four bookmarks, three files, one profile and one saved search. A different library message is expected if you're comparing it with an unrelated test library. Use a different passphrase for your own libraries.

OpenMarks reads the backup into a temporary database in memory. It checks the data and attachments and compares the library identifier and revision with your open library. The report includes total bookmarks, Trash, files, profiles and saved searches. Nothing is restored. The current library stays open.

| Result | What to do |
| --- | --- |
| Records and portable settings match | Keep the verified copy separately. The check covers the file you chose and the open library. An offline device may still have newer changes. |
| Records match but settings differ | Compare profiles and saved searches before deciding which copy to keep. Pairing details and machine paths stay local. |
| Same revision but different records | Keep both copies. Two devices can each change a different bookmark while offline and reach the same revision number. |
| Older backup | Preserve newer work. Make another verified backup before considering recovery. |
| Higher revision | Review the other copy separately. The higher number alone doesn't tell you which edits to keep. |
| Different library | Check that you selected the intended backup. Its revision belongs to another library. |

A wrong passphrase, damaged file or working file won't produce a successful backup report. Canceling a new check clears the previous result. Use **Restore encrypted backup** only in a separate empty library when you intend to restore.

## Keep a way out

1. In **Profiles & sync → Protection**, scroll to **Save recovery tools**. Save the ZIP somewhere you can reach if you lose the app. Extract it and open **Recovery.md**. This ZIP contains the tools only. Keep a separate verified backup of the library.
2. To practice first, extract **OpenMarks-Recovery-0.5.5-dev.zip**. Open **Recovery → Trial** in Terminal and run `python3 -B verify_trial.py`. This reads two saved revisions and a closed working profile. It compares the seven tables and the two attached files against known answers. Use `python3 -B verify_trial.py --protected` to include both encrypted examples. Their public test passphrase is **synthetic checkpoint only**.
3. For an actual recovery, quit the app. Copy the entire profile directory, including files beside the database. The folder is `~/Library/Application Support/OffByDefault/OpenMarks-Development` on the Mac. Use the tools on that copy. Inspect the library ID and revision before choosing which copy to recover. A working profile can contain a newer edit than the last backup.
4. In Terminal, open the **Recovery** folder. Replace both paths in the command below. Choose a new private destination outside the source folder.

~~~sh
python3 -B recover.py "/path/to/copied profile" --output "/path/to/new recovery"
~~~

Use Python 3.10 or later with SQLite 3.38 or later. Encrypted recovery needs Python cryptography with Argon2id support and the library passphrase. Prepare the dependencies before going offline. Windows users can use the bundled PowerShell wrapper. See **Recovery.md** for commands and how to reject older revisions.

**Recovery produces plaintext, even from a protected library.** Check for COMPLETE and review Report.json. Open Bookmarks.html to read the notes and links offline. Use Library.json to restore the data in a fresh library. Compare the last change and the files listed in Attachments.json. Keep the original. A missing passphrase or a discarded revision can't be reconstructed by these tools.

## Desktop pilot

The optional **OpenMarks-Pilot-Mac-0.5.5-dev.zip** runs the trial interface on Apple silicon. Open its OpenMarks folder in Terminal. Run `python3 -B check.py` and then `python3 -B OpenMarks.py`. You'll need Python 3.10 or newer with Tk, SQLite 3.38 or newer and cryptography with Argon2id support. This package doesn't install an app or change the main Mac library.

The source ZIP includes a desktop trial in **portable**. Follow its README to build it. Choose **New library → Yes** for encryption. Confirm a unique passphrase of at least 12 characters. **No** creates a plaintext library. Select **Backup** to store a verified copy after each save until you close or lock the library. Automatic copies can accumulate. Keep enough space on the destination.

Choose **Lock** after you finish editing. The pilot clears the open list, location and search. Use **Open** to select the library folder and enter your passphrase again. There's no automatic idle lock. A forgotten passphrase can't be recovered.

**Recover** creates a new library. Select a closed working folder or a backup from the Mac. Encrypted sources stay encrypted with the same passphrase. To protect an older plaintext library, close it and choose **Recover** on that folder. Choose encryption for the new copy. The original and its earlier backups remain plaintext.

**Export JSON** and the independent recovery tools write plaintext. For an encrypted copy, use **Backup**. Use only disposable data. The pilot ran on a Mac and still needs native Debian and Windows testing.

## Try the mobile editor

Start in an empty test library. The Mac ZIP includes a **Reader** folder. The separate Mobile ZIP contains the same editor, reader and two encrypted examples. Neither ZIP installs a native phone app.

1. Extract the ZIP. Open **OpenMarks-Mobile.html** in a browser that allows local JavaScript and Web Crypto. Select **Demo.omedit** and enter the public sample passphrase **OpenMarks demo 2026**. Never use that passphrase for your own files.
2. Search for Git. Open a card, edit its title or tags and choose **Save bookmark**. Add a link. Try archiving and restoring it. Use **Trash** to restore an item you moved there. The editor keeps separate notes for repeated addresses.
3. Choose **Save a copy**. Verify that the resulting .omedit file opens with your mobile passphrase before closing the original. Transfer it using storage you control.
4. On the Mac, choose **Profiles & sync → Inbox → Review mobile edits**. Select the file and enter its passphrase. The standalone demo starts as new links. Check only the rows you want, confirm and choose **Apply selected changes**. Reopening the same file should skip entries already applied.
5. Export a fresh selection from the Mac to try a two-way edit. Choose **Profiles & sync → Profiles**, name your profile, select collections and review the checked links. Expand **Edit on a phone or tablet**. Choose **Save editable copy**. Use a separate mobile passphrase with at least 12 characters. Store it safely. There's no passphrase reset for unsent edits.

### How editing works

The editor handles titles, URLs, collection paths, tags, descriptions, notes, favorites, reading status, archive and Trash. Enter one tag per line. Use a slash between collection levels. **Open saved website** asks before opening the full URL in the browser. A website visit can reveal the address to that site. Save any edits before switching apps. Hiding or locking the editor clears the unfinished form.

A Mac export includes all editable fields, **including private notes and tags**, bookmark and library IDs and a comparison value. It omits attachments, snapshots, original sources, visit dates and library keys. It accepts up to 5,000 checked active links and 8 MiB of JSON. Use the separate read-only export for a minimal selection or saved page text.

The editor keeps one encrypted working copy where local storage is available. Check the status after each save. **In memory only** means you need to save a file before closing. Private browsing, browser cleanup or uninstall can remove device data. **Forget** clears the working copy. Exported files remain. Work on one copy at a time. A file already in Files or Downloads won't automatically update.

### Check a conflict

Change the same bookmark on your Mac and in a mobile copy. Return the mobile file. Each row starts unchecked. Compare the fields marked **Mac** and **Mobile**. Checking a conflict takes the entire mobile version, including notes. Leaving it unchecked preserves the Mac version. If you need parts of both, keep the Mac version and copy those fields manually. Reviews expire after ten minutes and a changed library requires a new review. The Mac takes a checkpoint before applying selected changes.

Omitted rows and unchanged mobile rows leave Mac changes intact. The return process skips permanently deleted IDs and missing originals. It can move an item to Trash. It can't permanently erase one. A copy exported by a Mac belongs to that library. A collection started on the phone can add new bookmarks to a different library. After reconciling, export again to establish the next comparison.

### Share from a phone

The native targets are in the source ZIP. Apple builds require signing and a shared App Group for installation. The Android project needs an Android SDK. The browser editor has no system share extension. Physical device testing is pending.

- On iPhone or iPad, choose **Share → Save to OpenMarks** in Safari. Review the address. Confirming places it in the device-protected app group outside your passphrase-encrypted file. Open the editor, unlock or start a collection, and review **Shared links**. Save or dismiss each entry. The inbox holds up to 100 links.
- On Android, share one link as text to **OpenMarks**. Open or unlock the editor and choose **Review** under **Shared links**. Save before leaving. Pending Android links stay in memory and can disappear if the app process ends.

## Try the desktop additions

1. Use **Filter sidebar** to narrow collection paths, tags and saved searches. This leaves the main results and selection alone.
2. Choose **Saved searches**. Under **Search within**, select your study collection. Try `tag:Study -is:read OR has:snapshot`. You’ll see unread study links and any bookmark with a saved page in that scope. Check the match count, name the search and save it. Its sidebar count updates when the library changes.
3. Open **Organize → Health**. Check the repeated URLs count without contacting a site. Select individual trusted addresses and choose **Check selected** to run network checks.
4. In **Profiles & sync → Profiles**, choose a few public test links. Try the **Markdown** or **CSV** button. The main **Export** button still saves the full library as JSON.
5. Make a full backup before trying a new sync destination. Use a separate test library for file transfers.

## Take selected bookmarks to another device

**Try the example.** Extract the Reader folder, open `OpenMarks-Reader.html` in a browser, and choose `Demo.omread`. Use the public sample passphrase `OpenMarks demo 2026`. Search for `Git`, expand a bookmark and choose **Lock**. The browser must support Web Crypto for local files.

1. Open **Profiles & sync → Profiles**. Choose a profile or name a new one. Check each collection you want, including any subfolders. Clear the checkboxes for links you want to leave behind.
2. Expand **Encrypted copy for phone or tablet**. The default selection includes the profile name, titles, complete URLs and collection paths. Check for private addresses. Tags, notes and the latest saved text for each matching URL are optional.
3. Choose **Save encrypted reader file**. Use a unique passphrase of at least 12 characters. Your unlocked library passphrase won’t be accepted. If you forget the reader passphrase, export a new copy.
4. Save the `.omread` file in a location you control. Transfer it to the other device and open it in a trusted local copy of the browser reader or the iPhone and iPad development app. Only enter your reader passphrase. A file preview that blocks JavaScript can’t unlock a reader file.
5. Search any included text, filter by collection or show only links with offline page text. Choosing **Open website** sends a request to that site. The browser reader locks when the document becomes hidden. The native app locks when it enters the background.

Reader files are read-only snapshots. Each holds up to 5,000 links and 8 MiB of serialized content. To change the selection, export again. Attachments, Trash, archived records, visit history, original sources and sync credentials stay out. Keep your full recovery backup separately. The mobile target requires a development build signed for your device. The browser example can be tried without an iOS installation.

## Protect a test library first

1. Use **Profiles & sync → Protection → Set passphrase**. Choose a unique passphrase with at least 12 characters. Store it separately. There’s no reset or vendor recovery service.
2. OpenMarks checks that it can read the encrypted copy before removing the working SQLite file. Quit old versions first. Don’t run an older build against a converted library.
3. Choose **Save encrypted backup**. Store the resulting `.omlock` file on a different device or in a private folder of your choice. Choose **Lock and quit** and reopen the app to test the passphrase.
4. On a second Mac with an empty OpenMarks library, choose **Protection → Restore encrypted backup**. Select the backup, then enter the same passphrase. Verify a note, a favorite, a tagged bookmark and an attachment. A working file and a sync file can’t substitute for a backup in this dialog.
5. Choose **Saved here → Choose folder** for automatic recovery copies. In **Protection**, keep all copies or select 3, 5, 10, 25 or 50. Choose **Save settings**. After a successful save, OpenMarks can remove older verified generations of this library in that format from the active recovery and history folders. Manual exports and prior peer files stay separate. Leave retention at **Keep all copies** if you need a complete history.

**Check older copies separately.** Protection covers the working library, its new history, new recovery copies and new sync files. Turning it on won’t encrypt existing copies, old sync files, plaintext exports or files you’ve already sent to a browser. Browser inbox and outgoing extension files are readable on disk. Your file provider can retain previous versions. Deleting a file doesn’t guarantee erasure from the storage medium. The app keeps a readable library ID and revision for recovery checks.

The encrypted file limit is 256 MiB, including encoded attachments. OpenMarks decrypts and processes the library in memory while unlocked. Larger libraries need more memory and can take longer to save. Save an encrypted backup after important changes to profiles or searches. Ordinary library operations don’t require an account.

### Recover outside OpenMarks

The Mac package includes `read_encrypted.py`. With Python 3 and the tested `cryptography` 46.0.5 package available, run the following command in the directory containing the script and your backup. Use new output filenames.

```sh
python3 read_encrypted.py OpenMarks.omlock recovered.json --settings settings.json
```

Enter the passphrase at the prompt. Both outputs are **plaintext**. Use `--purpose local` to recover from a copy of `Library.omlock`. The separate `--purpose sync` mode recovers only the transferred record set. Keep the original files until you’ve checked the results.

## Organize bookmarks

- **Search.** Plain words match titles, URLs, collections, tags, notes, descriptions, filenames and saved page text. Combine filters with spaces. Try `tag:"Network Security" domain:example.org after:2025-12-31 before:2027-01-01`. Dates use the creation date and exclude both boundary days. A domain includes its subdomains. Use `text:firewall` for an indexed whole word, `"access policy"` for a phrase, `is:favorite`, `has:attachment` or `has:snapshot`. The search index is built in memory. OpenMarks doesn’t extract text from arbitrary binary documents.
- **Smart collections.** Open **Organize → Searches** to create, edit, rename or remove a saved search. Use spaces for required terms. Use uppercase `OR` to separate alternatives. A leading minus excludes a term. Double quotes keep a phrase together. Try `collection:"Work/Guides" added:7d` for recent bookmarks in that collection and its children, or `domain:example.org is:unopened`. The time window updates when a search runs. Select a new scope if a saved collection or tag has been renamed. Saving a search doesn’t duplicate or move its results. **Protection → Export settings** creates readable JSON with profile rules and searches. Import adds entries to the same library. Review renamed entries and reconnect browser destinations on the new device.
- **Duplicates.** Open **Organize → Duplicates**. Compare exact URL matches and choose a record to keep. Merge retains its title, collection and status, combines notes, descriptions, favorites, tags and supporting files, and moves other records to Trash. Imported source material stays with each original. Choose **Keep separate** to leave the group unchanged.
- **Tags and collections.** Drag a bookmark to a sidebar collection to move it or to a tag to add it. **Organize → Tags** renames a tag everywhere, including Archive and Trash. Enter an existing name to merge. Delete requires a second click.
- **Bulk editing.** Choose **Select**, mark rows on this page and choose **Edit selected**. Change the collection, add or remove tags, set favorites or change reading status together. Changing pages or filtering drops hidden selections.
- **Permanent deletion.** In Trash choose **Select**, mark the records and choose **Delete permanently**. Check the confirmation and delete. This removes the record and files from the current library. It leaves a deletion marker for sync. Earlier backups, exports and other devices may still hold the content.
- **Attachments.** Open a saved bookmark and expand **Attachments and snapshots**. Add a file up to 16 MiB. Save a copy or save and open it in Quick Look. Either action leaves a readable file where you choose. Verify the copy before removing its attachment.
- **Webpage snapshots.** Choose **Save page text** to capture readable UTF-8 HTML or text, including the address and time. Expand **Read snapshot** to view it offline. The response limit is 2 MiB. Scripts, styles, layout and images aren’t archived.
- **Bookmark health.** Filter the library first. Under **Organize → Health**, select trusted URLs and run the check. Each exact URL is requested once per batch. Counts reflect the individual bookmarks in the current results outside Trash. Filter by result, then select one bookmark and choose **Edit one**. **Compare duplicates** opens the library-wide comparison. Use `health:missing`, `health:redirect`, `health:available`, `health:inconclusive` or `health:unchecked` in search. Checks clear on quit or when you choose **Clear all checks**. OpenMarks sends a HEAD request including the query. It reports 404 and 410 as missing. Some sites reject HEAD or require sign-in. Treat those results as inconclusive. The checker won’t follow redirects, rewrite links or delete records.
- **Site icons.** Use **Get icon** in details to request one icon. Legacy automatic settings are ignored. It requests only the site’s HTTPS `/favicon.ico` on the standard port. It omits the page path and query. Requests still reveal your IP address to the site. Page snapshots and link checks send the page address. Only request sites you trust.


## 1. Make a Study profile

1. In **Profiles**, choose **New profile**. Enter Study and select the collection containing your reference guides.
2. Choose each nested collection you want. A parent doesn't automatically include its children. Clear the checkbox next to any individual link you want to exclude. Choosing the same bookmark in two profiles doesn't duplicate the underlying note.
3. Check the preview. It shows the title, collection path and full URL. Check private domains, query strings and fragments. Anyone who receives a file can see those fields.
4. Choose **Save profile**. Use **Browser HTML** for browser import or **Reading list** for an offline page. You can export an unsaved selection too.

New active bookmarks in a selected collection appear the next time you preview it. The saved scope uses collection IDs and excluded bookmark IDs. New collections stay out until selected. The browser file groups folders and sorts links by title, URL and then ID. It excludes notes, tags, descriptions, attachment bytes, sources, visit times, archive and Trash. Check your browser before importing again. It may create duplicates.

**Markdown and CSV.** Both use the same reviewed links, including repeated placements. Markdown creates one grouped reading list. CSV contains title, URL and collection columns. It quotes cells, doubles internal quotes and prefixes spreadsheet formula characters with an apostrophe. Treat this as a convenience export. The Markdown list isn't a set of importable notes. CSV import isn’t included.

**Profiles limit selected exports.** They don’t limit library sync. Anyone using an unlocked library can read its contents. Keep unrelated or restricted data in separate libraries. The toolbar's **Export** still creates a full, unencrypted JSON recovery file. You don't need a profile to use it.

## 2. Find and recover an older note

Choose **History → Save revision** before a large change. This stores a complete local copy. For automatic copies, use **Saved here → Choose folder** with a separate destination. History lists local snapshots and completed generations in that connected folder. Open a revision to verify checksums, attachments and the library ID. A failed check prevents recovery.

Choose the current library or another saved revision for comparison. You can narrow the list to a collection and its children. Select the bookmarks you want and export their active links or restore changes against the current library. Compare the older values carefully. Restore applies the entire selected editable record, including notes, URL, folder, tags, reading status, favorite and Trash status. It keeps existing local attachments, source material and visit history. Use a full restoration for attachment recovery.

OpenMarks saves a checkpoint before restoring. Reopen that checkpoint to undo edits. If a recovered item didn't previously exist here, move it to Trash to remove it from active views. By default copies accumulate until you remove them. A local checkpoint alone won't protect against disk loss.

## 3. Connect a browser

The Mac download contains three development extension folders. Use disposable browser profiles and test links. These extensions haven’t been published to a browser store.

### Safari on Mac

Use Apple's [temporary extension instructions](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension) with the extracted **Extensions/Safari** folder. This build uses a file handoff and doesn’t require native host pairing.

Choose **Current page** or **Select tabs**. Check the full addresses and leave only the desired tabs selected. Name a group of tabs, then click **Prepare capture file** and **Save Safari.omcapture**. In the Mac app choose **Profiles & sync → Inbox → Open Safari capture**. Pick the file and review the batch. The download and pending inbox are readable. Remove the original file when you’re done with it. Opening the same file again creates another batch. Safari doesn’t monitor bookmarks. For the other direction, export Browser HTML and review it before importing into Safari.

### Firefox and Chromium

1. Put the app and the unpacked **Extensions** folder in stable locations. If using **Inbox → Show extensions**, copy that folder outside the signed app before loading it in a browser.
2. For **Firefox**, open `about:debugging#/runtime/this-firefox`, choose **Load Temporary Add-on** and select the Firefox manifest. Load it again after restarting Firefox. For **Google Chrome or Chromium**, open `chrome://extensions`, enable Developer mode and choose **Load unpacked**. Select the Chromium directory and copy the displayed extension ID.
3. In **Inbox → Pair browser**, select your browser. Chrome and Chromium require the extension ID. Pairing writes or replaces the per-user native messaging manifest for `org.offbydefault.openmarks` in the selected browser's configuration. Only pair the build you inspected. If you move the app, pair it again.
4. Open the extension and choose **Connect this browser**. Match its eight-character code in **Profiles → Browser destination**. Reopen Profiles if needed. Save the profile to remember that destination.

### Bring bookmarks in

Choose **Current page** or **Select tabs** in the extension. Review the checked links before sending. Private and internal tabs are skipped. Tab selection requests optional tab access. It reads the current window on demand. A batch accepts up to 250 links and the native message limit is 900,000 bytes.

Choose **Inbox → Refresh**. Open a batch and check its links. **Add selected** saves the checked links and closes the batch. Unselected captures are discarded. Exact URL matches are labeled so you can decide whether to keep a separate note.

### Review changes made in Firefox or Chromium

After creating a managed browser folder, send an updated profile from the Mac. In the extension choose **Review browser-only links** before replacing the folder. OpenMarks compares the current managed folder with the pending profile. Differences may include new links, edits and links intentionally left out. All boxes start clear. Choose the links to return to the Inbox. The extension checks the folder and profile again before sending. Review them in OpenMarks and select the destination collection.

Returned links create separate records. An edited title doesn’t overwrite existing notes. Review any matching URLs before importing again. The extension doesn’t propagate browser deletions.

### Send a profile out

Choose **Send to extension** after checking the destination code and selected links. In the extension choose **Review browser folder**. This requests the browser's broad bookmarks permission. Review additions and links left behind. **Create reviewed folder** builds and checks a new browser folder. The previous one stays available with a previous label. Inspect any partially built folder after an interruption. OpenMarks doesn't delete browser bookmarks. Earlier copies remain visible until you remove them in your browser.

Choose **Clear extension snapshot** for the selected code to remove its pending export. Removing a profile leaves previously sent copies intact. Disable or remove the extension in the browser to stop using it. You can remove its registration file named `org.offbydefault.openmarks.json` from the corresponding NativeMessagingHosts folder when it's no longer used. The app doesn't watch your browsing history or automatically mirror later browser edits.

## 4. Reopen a research session

**Sessions → New session** saves the selected titles and links as separate bookmark records under `Sessions/<name>`. A named window capture from the extension uses the same location by default. The originals stay intact. On another Mac, transfer the library or run a reviewed sync. Open the session, check the links you want and choose **Open selected links**. Each action opens up to 25 URLs in your default browser. You won't get a live replica of another machine's windows.

In the bookmark editor, **Suggest from** limits related links and tag suggestions to a profile. Suggestions use shared hostnames, tags and collections. Selecting a suggested tag changes the draft. Save to keep the new tag.

## 5. Sync two copies of one library

**With protection enabled, both Macs use the same end-to-end encryption key from the original encrypted backup.** Without protection the sync file is readable. It contains every bookmark's title, address, collection path, description, tags, notes, favorite flag, creation date, reading status and Trash state. Sync also carries permanent deletion markers. Profile exclusions don't apply. Attachments and saved text require a separate manual review. Original source documents, icons, visit times, empty collections and device preferences stay outside this exchange. Keep a full backup.

1. Start both Macs from the same library. Use the encrypted backup from the first Mac. For an unencrypted library, restore a full JSON export into an empty library. Setting the same passphrase independently creates different keys. Independently importing browser HTML creates unrelated IDs.
2. On the first Mac choose **Sync → Compare folder**. Pick a separate private directory outside the working library. Alternatively, choose **Compare WebDAV** and use an existing HTTPS directory with the exact filename `OpenMarks.sync.omlock` for encrypted sync or `OpenMarks.sync.json` for plain sync. Use a dedicated app password. OpenMarks holds the credential in memory for this review. The review expires after ten minutes.
3. Check the destination. Review the proposed additions, edits, moves and Trash changes. Choose a side for every conflict. An edit on one device and a move to Trash on another requires a decision. A single choice selects the whole record. Make a separate copy first if you want to combine both notes.
4. Apply and verify. Wait for the destination to reach the other device before comparing there. Use one writer at a time with a file sync provider. Run the comparison on both devices again after changes.

### Select files and switch storage providers

1. Update both apps to 0.3.5 or later. Enable **Review attachments and saved page text** before choosing a folder or WebDAV file. Each file starts unchecked. Review its bookmark, filename, byte count, SHA-256 digest and direction. **Send** copies to the destination. **Receive** adds a local copy. The sync packet, including all bookmark fields and file encoding, must fit within 32 MiB.
2. Choose only the files you want. Different versions of the same filename stay separate. Matching content with the same name, type and bookmark is skipped. Removing a file locally leaves the remote copy intact. A later review can offer it again. Permanently deleting the parent bookmark removes the files from the shared packet after confirmation. Earlier backups can retain them.
3. Once a destination contains files, both clients must enable manual file review to read it. Older software can’t read the new packet. Automatic sync remains available for bookmarks-only destinations. Enable library protection first if the files need encryption.
4. Before switching, compare with the old location and reconcile pending changes. Ensure the Mac has every file you need. Select the new folder or WebDAV destination, review what will travel, and confirm the change. The switch uses the contents of this Mac. It doesn’t fetch missing files from an offline provider. OpenMarks remembers the last verified location and leaves the previous destination intact. It doesn’t retain a WebDAV password across restarts.
5. Verify the new location independently on a second device before retiring the previous one. After a timeout, check both ends before retrying. Use **Saved here** to switch the separate full recovery folder.

### Automatic checks

**Automatic sync is optional.** Check the five-minute sync box during review and apply it. OpenMarks checks while the app is running and idle. It skips active dialogs, selection and drag operations. A conflict, a Trash change, a deletion, a batch of ten or more changes or a connection error pauses automation for review. Use **Sync → Stop automatic sync** to stop. For WebDAV, the credential stays in memory while automatic sync is active. Quitting ends the session. Re-enable it after restarting.

If the other Mac permanently deleted an active bookmark, save a new duplicate first if you want to retain the content. Move the original to Trash before comparing again. Read the deletion summary before approving it. Converting to encryption creates a separate sync file. Retire the older plaintext workflow on both Macs.

OpenMarks compares the two records with the last verified digest for that destination. It keeps one-sided additions. It doesn't interpret absent records as deletions. Trash changes and large updates require an extra check. It saves a full local checkpoint and keeps a copy of the prior destination file before writing. A readback must match the proposed file before local changes are applied. WebDAV requires a strong ETag and conditional writes. The file size limit is 32 MiB.

If the folder goes offline, the file disappears or the destination changes during review, reconnect and compare again. A network interruption may occur after the server accepts an update. Check both sides before retrying. The server and your local database can't commit as one transaction. A local readback can't confirm that a provider has replicated a file to another machine. Avoid simultaneous writers and keep the live SQLite file on local storage.

## Test boundaries and references

The 0.5.5 Apple builds compiled for device and Simulator. The Mac walkthrough edited and returned a copy in WebKit. Both mobile bridges ran in simulations. No phone, live share sheet or Android APK was tested.

The app was tested with synthetic bookmarks and local directories. Browser API calls, page requests and WebDAV responses were simulated. The cryptography hasn’t had an independent security audit. WebKit loaded the Safari manifest. Browser capture and folder comparisons used simulated APIs. Live browser installation, Safari downloads, provider behavior, two physical Macs and VoiceOver remain unverified.

- [Apple share activation for web URLs](https://developer.apple.com/documentation/bundleresources/information-property-list/nsextension/nsextensionattributes/nsextensionactivationrule/nsextensionactivationsupportsweburlwithmaxcount)
- [Android receiving shared data](https://developer.android.com/training/sharing/receive)
- [Android build requirements](https://developer.android.com/build/releases/agp-8-8-0-release-notes)
- [Firefox development installation](https://extensionworkshop.com/documentation/develop/temporary-installation-in-firefox/)
- [Chrome development installation](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world)
- [Chrome native messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging) and [Mozilla native manifests](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Native_manifests)
- [Nextcloud WebDAV setup](https://docs.nextcloud.com/server/latest/user_manual/en/files/access_webdav.html) and [WebDAV operations](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/WebDAV/basic.html)
