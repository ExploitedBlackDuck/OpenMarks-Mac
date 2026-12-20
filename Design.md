# OpenMarks · Find a saved page in seconds

*Standalone design proposal • December 12, 2026*

Use the shared pottery studio reference when reviewing the visual hierarchy of the list, gallery and sidebar.

Open the [interactive sample](prototype/OpenMarks.html) locally. Search for **borrowing**, switch to Gallery and open the Rust book. Try saving the same URL with a different note. The sample uses invented data and changes disappear on reload. Its JSON download contains the demo records, including Trash. It isn't the proposed backup format. Only the explicit **Open website** action should visit a website.

## What the user sees

Start with the collection they were using, a search field and one primary action, **New bookmark**. The first launch offers **Start empty** and **Import bookmarks**. Offer sample content only when asked. Don't ask about sync or require an account before the first save.

| Location | Design | Behavior |
| --- | --- | --- |
| Sidebar | All Bookmarks, Favorites, Unread, Archive, Trash, then collections and tags | Show counts. A parent collection includes its descendants. Make long lists searchable and collapsible. |
| Toolbar | Search and New bookmark | Search the current scope, including notes and saved passages. Offer a way to widen an empty search to all active bookmarks. |
| Results | Local symbol, title, site, collection, date and star | Show an unread dot and announce that state in text. A star changes only favorite status. |
| Details | Exact URL, title, collection, reading status, tags, notes and explicit Open website | Selecting a row opens its details without contacting the site. Editing a note must never mark the source as read. |
| View options | List and Gallery | Make the comfortable list the default. Retain one collection, sort, search and selection across views. Put compact density in View options later. |
| Storage | A small status line and a Library settings panel | Keep a normal save quiet. If a copy falls behind, show what is missing and offer a retry. |

The default keeps the user's notes a single click away. A frequent reader may want faster opening. Compare row-to-details with title-to-website in a usability trial. Keep an explicit keyboard action for both. Don't infer reading from opening a link.

## Interaction rules

**Add.** Accept a full HTTP or HTTPS URL. Reject embedded login credentials, control characters and unsafe schemes. An empty title falls back to the host. Prefill the selected collection or tag. No network lookup is necessary. Preserve the URL exactly after trimming surrounding whitespace. Keep escaped slashes, case, query order and fragments.

**Handle duplicates.** When the URL already exists, show where it lives. Offer **View existing**, **Keep both** and **Cancel**. Never replace a note because a URL matched. A separate comparison key can suggest similar links, but can't become the record ID. The demo implements Keep both and Cancel.

**Search.** Match all words across title, domain, original URL, description, tags, breadcrumb, notes and passages. A search for “rust borrowing” can match a title and a note. Clear the search without changing collections. Distinguish an empty library, empty collection and no matches.

**Organize.** A bookmark has one collection and multiple tags. Favorites and reading status remain independent. All Bookmarks excludes archived and trashed items. Archive preserves the item. Trash preserves its previous status. Undo or Restore returns it to that status. Ask before permanent removal. Explain how retained backups affect deletion.

**Edit.** Keep the full URL selectable. Let people copy the link, a Markdown link or a quoted passage with its source. Ask before discarding an edited draft. If storage fails, keep the draft and show Retry or Save a copy. Cancel leaves the original unchanged.

## Layout and accessibility

The starting measurements below are design choices for the sample. Use native platform conventions in the application.

| Available width | Proposed layout |
| --- | --- |
| Above 1020 CSS pixels | A 234 px sidebar and a flexible results pane. Show collection and date. Open a focused editor on selection. |
| 761 to 1020 | Use a 207 px sidebar. Hide the collection column before reducing title width. Keep details available. |
| Up to 760 | Show one main pane. Move navigation to a dismissible drawer. Use a labeled plus button. Drop dates and collection columns. Use a full-height editor at large text sizes. |

Use system fonts, one blue accent for navigation and primary actions, and an amber favorite star. Respect dark mode, text scaling, contrast settings and reduced motion. Use a title around 28 px and a row title around 15 px as starting sizes. Truncate only the list preview. Let details wrap. Keep touch targets at least 44 by 44 CSS pixels in the prototype. Test large text, narrow phones and long non-English names.

- Native desktop shortcuts should include Command or Control with F to search and N to add. Browser shortcuts can take precedence in the HTML sample. Include visible controls.
- In the production list, arrows select a row, Return opens details and Command or Control with Return opens the website. Escape exits the current layer. Return focus to the invoking control.
- Announce counts, selected collection, favorite state and save failures. Verify the drawer, editor and search with keyboard and screen reader. Never announce sensitive note text unexpectedly.
- Generate local symbols by default. Any site icon or preview retrieval needs an explicit choice and a clear disclosure. Avoid third-party favicon services and background URL checks.

## First usability review

Give testers a new library. Ask them to save a page without signing in, retrieve it using a remembered phrase, keep a second annotation on the same URL, and undo a deletion. Then disconnect the backup location. Ask which changes would survive an uninstall. Record any task that needs coaching. Use that evidence to adjust the design before adding controls.

The sample demonstrates the populated library. First-run import, full nested navigation, permanent deletion, actual backup status, keyboard row navigation and durable storage remain development work. See [storage](Storage.md) and the build brief.

## Design sources

Apple's [split views](https://developer.apple.com/design/human-interface-guidelines/split-views), [searching](https://developer.apple.com/design/human-interface-guidelines/searching) and [accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility) informed navigation, search and touch targets. Checked December 12, 2026. The layouts and interaction choices here are proposals for OpenMarks.
