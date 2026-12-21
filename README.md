# Maruko

Format and move your browser bookmarks.

Maruko is a macOS app that cleans up your Chrome bookmarks. It works together with a small companion Chrome extension: Maruko analyzes your bookmarks and previews the cleanup, the extension applies the change through Chrome's own `chrome.bookmarks` API. No exporting, no importing, and it works with Chrome running and Sync on, so the cleanup propagates to your other devices too.

![Maruko Screenshot](docs/demo.png)

- Removes duplicate bookmarks.
- **Recent** shows up to 20 bookmarked URLs opened in the last 30 days, newest first.
- **Routine** shows up to 20 regular destinations. It keeps your Chrome order and appends newcomers.
- Lists every change for review. Leave any of them out, or pick which copy of a duplicate to keep.
- Applies changes only after you confirm.
- Setup is a one-time pairing with the companion extension. See [Extension setup](docs/extension-setup.md).

Requires macOS 26.0 or later and Apple Silicon.

## Managed folders

Create **Recent** and **Routine** anywhere in Chrome before formatting. Maruko uses the first matching folder for each name, checking the bookmarks bar first. It manages direct bookmarks and leaves subfolders in place.

Bookmarks directly on the bookmarks bar are excluded from both lists before ranking. Maruko matches normalized URLs and removes existing managed copies when you confirm. Moving a shortcut into a folder on the bar makes it eligible again.

Bookmarks from any editable folder can appear in both lists. Maruko copies them and keeps your original organization. If an older version moved your only copy into Recent, Maruko moves it to Other Bookmarks when it leaves. Ordinary duplicate removal still applies outside these lists.

Routine counts local calendar days over four rolling seven-day periods ending today. New entries need four days across at least two weeks and a visit in the last 14 days. Existing entries need two days and a visit within 21 days. Ranking weighs days (40%, capped at 14), weeks (30%), recency (20%, halving every seven days), and existing membership (10%). Leaving and returning resets placement.

History stays local. If Chrome reports incomplete history, Maruko warns you and skips both lists. Review the preview before applying.
