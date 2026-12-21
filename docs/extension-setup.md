# Formatting through the Chrome extension

Maruko formats bookmarks through a small companion Chrome extension, the Maruko Companion. The extension applies changes **through Chrome itself** (the `chrome.bookmarks` API) while Chrome runs, so Chrome Sync journals every edit like one you made by hand. No need to quit Chrome, and it works whether or not the profile syncs bookmarks.

Maruko stays in charge: it analyzes the bookmarks the extension sends, shows the usual preview, and only after you confirm does the extension apply anything.

## One-time setup

Create folders named **Recent** and **Routine** in Chrome. If you already use Recent, keep it and add Routine. Reload Maruko Companion 1.3.0 in `chrome://extensions` after upgrading.

Everything starts from **Google Chrome** in Maruko's sidebar. The steps there mirror these:

1. **Install…**. Maruko copies the bundled extension to a folder and reveals it in Finder. (Open the button's menu for *Export to Folder…* if you'd rather keep it somewhere you choose.)
2. In Chrome, open `chrome://extensions` (**Copy Address** puts it on the clipboard) and switch on **Developer mode** (top right).
3. **Drag the `ChromeExtension` folder** from Finder anywhere onto the extensions page. Or click *Load unpacked* and pick it.
4. Click the Maruko icon in Chrome's toolbar (pin it via the puzzle-piece menu if it's hidden) and **paste the pairing code** shown in Maruko.

The moment the extension reaches Maruko, its status changes to **Paired**.

The pairing code is `port-token`: the extension only talks to `127.0.0.1` and Maruko rejects any request without the token, so nothing else on the machine (or a web page) can drive it.

## Day-to-day flow

1. Open Maruko. The local listener starts with the app. **Scan** (⌘R) brings Chrome forward.
2. In Chrome, click the Maruko icon → **Scan Bookmarks**. The extension sends the live bookmark tree plus the last visit time and distinct local visit days for recently opened bookmarked URLs.
3. Maruko removes duplicates, then curates Recent and Routine (see the main [README](../README.md)), and lists the changes.
4. Review the changes. Uncheck any you do not want, or select a duplicate and choose the copy to keep in the inspector. Then click **Apply** (⌘↩) and confirm.
5. In Chrome, click the Maruko icon again. The extension applies the changes. **Keep the popup open until it finishes.**

Chrome Sync then propagates the cleanup to the server and your other devices.

## Safety

- Before analyzing, Maruko saves the **full tree the extension sent** to
  `~/Library/Containers/com.mellowfleet.Maruko/Data/Library/Application Support/Maruko/ExtensionSnapshots/`
  (last 10 kept, with history excluded from new snapshots). There is no automatic undo yet. The snapshots are for manual recovery. **Activity** lists past cleanups, and its context menu shows the snapshot in Finder.
- Enterprise-managed bookmarks are never touched.
- Individual operation failures don't abort the run; they're collected and reported in the summary.

## Updating the extension

When a Maruko update ships a newer extension, opening Maruko re-exports it automatically and shows a reminder: open `chrome://extensions` and click **Reload (⟳)** on Maruko Companion.

## Troubleshooting

- **"Open Maruko on this Mac, then try again."** The listener only runs while the app is open.
- **Port in use**. Maruko falls back through ports 38765–38769. The pairing code embeds the port, so if it changed, re-pair (the popup's *Pair Again…* button).
- **Regenerate the pairing token**. Delete the `maruko.extensionPairingToken` default (`defaults delete com.mellowfleet.Maruko maruko.extensionPairingToken`), relaunch Maruko, re-pair.
- **Popup closed mid-apply**. Reopen the popup. If the bookmark tree changed, scan again for a fresh list. Chrome applies edits individually and cannot roll back a partial run.
- **Deleted Maruko or its container**. Chrome's loaded copy of the extension lives inside Maruko's container, so it breaks if the container is removed. Re-run *Install…*, or use *Export to Folder…* to keep it somewhere permanent.
- **Huge profiles**. Applying thousands of edits can take a while, and Chrome Sync may throttle very large bursts; the edits are journaled, so sync catches up on its own.

## Development

The extension source of truth is [`extension/`](../extension/) at the repo root (it's bundled into `Maruko.app/Contents/Resources/extension/` at build time). For extension work, load the repo checkout directly via *Load unpacked*. Edits are picked up with a single Reload, no app rebuild.

Run the companion tests from the repo root with `node --test tests/popup.test.js`. The tests use mock Chrome APIs.
