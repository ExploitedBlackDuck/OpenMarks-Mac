# OpenMarks • threat model

**0.5.24-dev · Apple silicon · December 19, 2026 · ENG-02 / ENG-07**

Owner for all rows is the OpenMarks maintainer. Stable release remains on hold. Revisit changes to browser permissions, import display, network transports, sync and storage.

## Authority and assumptions

Websites influence titles and URLs. Browser selection crosses the extension and native host into a private inbox. HTML from OpenTube or a browser and Markdown from disk enter the import preview as untrusted text. The user chooses what to save. The Rust worker owns the local library. Explicit page checks can reach external hosts. Sync and exported files cross into storage the user controls. Assume a trusted installed host and local account. An encrypted library doesn't make a plaintext export confidential.

| Scenario | Priority and harm | Decision and authority | Evidence and expected result | Residual risk |
| --- | --- | --- | --- | --- |
| TM-OM-01 | Medium. Directional characters can disguise a title, warning or link during review. | Mitigate under OM-01 and OM-02. ui/app.js previewText exposes control values and preserves the input. | tests/ui.cjs. Check four fields and original text at three widths. | This covers import preview only. Similar-looking Unicode domains and other views still require judgment. |
| TM-OM-02 | High. An unsolicited browser message can introduce a local action or private metadata. | Mitigate under OM-01. mac/Host.swift bounds frames. mac/Exchange.swift checks the selection. | tests/sharing.cjs and tests/extension.cjs. Reject forbidden links and exclude private tabs. | Verify signed extension permissions with a disposable browser profile. |
| TM-OM-03 | High. A page check could disclose a private destination. | Mitigate under ENG-04 and OM-03. mac/PublicPage.c applies address and scheme rules. | tests/PublicPage.c. Refuse a loopback connection. | Managed proxies and actual outbound traffic remain unverified. |
| TM-OM-04 | High. Stale or interrupted sync can remove bookmarks or attachments. | Mitigate under OM-04 and ENG-05. Compare revisions and retain recovery history. | tests/SyncTests.swift. Reject stale writers and check encrypted history. | Repeat on removable storage and another device. |

## Review limits

A forged title can mislead the reader. File tampering and exhaustion threaten availability. Unapproved host calls can elevate privileges or disclose browsing history. Import metadata records the local source, with no proof of authorship. Avoid recording full URLs in diagnostics. Test keyboard-only confirmation, mixed scripts and a cancelled import before promotion.

## December 18 regression check

Focus the import preview and use Left or Right to change pages. Modified keys and page boundaries leave the preview in place. See `tests/ui.cjs`.

## December 18 packaged interface check

With the import list focused, use Home or End to jump to the first or last page. Focus returns to the list when a paging button becomes disabled. See `tests/ui.cjs`.

## December 18 · Hidden and offline controls

When every URL matches, the preview explains how to show the skipped bookmarks again. Import stays disabled while nothing is selected. See `tests/ui.cjs`.

## December 19 regression check

Use Next matching URL in the import preview to review duplicates across pages. It wraps to the first match. Only Skip matching URLs changes which bookmarks you import. Covered by `tests/ui.cjs`.

## December 19 follow-up

Packaged keyboard simulations now cover Tab and Shift+Tab with matching URLs visible and hidden. Native focus testing remains open. See the Mac checks.

## December 19 interruption checks

The paired review verified matching interfaces and rebuilt icons. Native focus checks remain blocked by macOS application registration. Scope and limits.

## December 19 startup check

Development and review builds exited cleanly without a graphical session. The local crash review tool keeps allowlisted metadata only. See scope and limits.

## December 19 failure handling

The offline self-test now reports the failed step and exits normally on an invalid sample or backup check. Checks and limits.

## December 19 draft protection

Quitting protects unsaved bookmark edits when the draft check fails. A pending save keeps the app open. Checks and limits.

## December 19 keyboard saving

Command-S saves an editable bookmark. You can retry a failed save without retyping the draft. Checks and limits.

## December 19 discard confirmation

Repeated Cancel clicks share one discard prompt. A changed draft stays open. Checks and limits.

## December 19 editor focus

A failed bookmark save restores the original field and text selection. Checks and limits.
