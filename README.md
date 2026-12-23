# Messages Diet

This repository holds the app source and the GitHub Pages website. A native macOS app that shows which Messages conversations own your storage, makes byte-identical attachments share one copy on disk (APFS clones — every bubble still opens), and archives/removes attachments you no longer need while keeping every chat's text.

**Version 0.1.8 (alpha).** One-time price target $24. Direct download; not a Mac App Store app (it needs Full Disk Access to read `~/Library/Messages/chat.db`).

**Published:** [landing page](https://sigeonpexsennistex.github.io/messages-diet/) · [GitHub repo](https://github.com/sigeonpexsennistex/messages-diet) · [releases](https://github.com/sigeonpexsennistex/messages-diet/releases) · **QA:** [QA-REPORT.md](QA-REPORT.md) (22 Dec 2026).

![App icon](Resources/AppIcon-1024.png)

## What it does

- **See the weight** — per-conversation size ranking; attachment count, biggest files, total.
- **Collapse exact duplicates** — finds files with identical bytes and replaces extra copies with APFS clones of one canonical copy, so they share storage without deleting a file. `clonefile(2)`.
- **Archive / remove** — after a backup, chosen attachments move to Messages Diet's archive and their database rows leave `attachment` / `message_attachment_join`. Message rows (and their text) stay.
- **Unlinked attachments** — attachment rows with no message link are listed in their own group instead of being hidden.
- **Undo** — the last removal can be restored from the toolbar: files and the exact database rows go back.
- **Receipt** — before/after totals in the UI.

Everything is local. The app makes no network requests.

## Requirements

- macOS 14 or later on Apple silicon (built for arm64 on macOS 27.3).
- Full Disk Access for Messages Diet: System Settings → Privacy & Security → Full Disk Access → add the app.

## Install with Homebrew (one command; free, no Gatekeeper prompt)

```sh
brew tap sigeonpexsennistex/messages-diet && brew trust --cask sigeonpexsennistex/messages-diet/messages-diet && brew install --cask messages-diet
```

The tap is [sigeonpexsennistex/homebrew-messages-diet](https://github.com/sigeonpexsennistex/homebrew-messages-diet). Homebrew 7 requires `brew trust` for a non-official tap. This installs Messages Diet into `/Applications`, clears Homebrew’s quarantine flag, and opens the app. Messages Diet still needs Full Disk Access: System Settings → Privacy & Security → Full Disk Access → turn on Messages Diet.

On first launch the app shows the Full Disk Access steps. After granting access, press Try Again (or quit and reopen the app). After installing an update, check that the Messages Diet switch is still on — the ad-hoc signed build changes and macOS can reset that permission.

## Direct DMG/ZIP (Gatekeeper on)

With Gatekeeper on, macOS blocks both Messages Diet.app and **Install Messages Diet.command** on first launch. The installer cannot run to clear the quarantine flag. The direct-download route is: dismiss the block, then System Settings → Privacy & Security → Security → **Open Anyway** → authenticate. The [first-launch guide](https://sigeonpexsennistex.github.io/messages-diet/first-launch.html) has the exact steps.

## Run it from source

```sh
./scripts/build_app.sh          # builds dist/Messages Diet.app, zip and dmg
open "dist/Messages Diet.app"
```

### Try it without touching real Messages

The demo builder makes a synthetic `chat.db` and attachments in `.build/demo` and prints the command:

```sh
python3 scripts/make_demo_data.py --out .build/demo --large
MESSAGES_DIET_DB_PATH="$PWD/.build/demo/chat.db" \
MESSAGES_DIET_SUPPORT_DIR="$PWD/.build/demo/support" \
  "dist/Messages Diet.app/Contents/MacOS/MessagesDiet"
```

`MESSAGES_DIET_DB_PATH` overrides the database path and `MESSAGES_DIET_SUPPORT_DIR` moves the support folder, so this test never reads or writes the real Messages database. Delete `.build/demo/support` to start fresh.

## Build, test

```sh
# If SwiftPM cannot write its default caches in a sandboxed shell:
export TMPDIR="$PWD/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
swift test --disable-sandbox --scratch-path .build

./scripts/build_app.sh
```

The sixteen tests cover chat/attachment scanning, unlinked attachments, duplicate detection, clone collapse (content hash unchanged, duplicates no longer offered), removal (rows + files + message text kept), undo, missing files, BLOB round-trips, real-schema delete triggers, the cache flag, tombstone cleanup and the rehash guard.

A public download needs a **Developer ID Application** certificate and notarisation, which this machine does not have yet:

```sh
SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
NOTARY_PROFILE="notary-profile" ./scripts/build_app.sh
```

Until then the build is ad-hoc signed: it runs on this Mac, and with Gatekeeper on a browser-downloaded copy gets the one-time block. The DMG and ZIP include **`Install Messages Diet.command`**, but Gatekeeper blocks the script before it can run. Use the Homebrew tap above (no prompt), or follow the Open Anyway steps in [first-launch.html](first-launch.html).

## Where data goes

| Thing | Path |
|---|---|
| Database backup | `~/Library/Application Support/MessagesDiet/Backups/<batch>/chat.db` |
| Archived attachment files | `~/Library/Application Support/MessagesDiet/Archive/<batch>/<attachmentID>_<name>` |
| Undo records | `~/Library/Application Support/MessagesDiet/Removals/<batch>.json` |
| Used undo records | `.../Removals/Undone/` |

Before any removal the app checks that Messages is not running (`com.apple.MobileSMS`), makes a consistent SQLite backup of `chat.db`, then moves files into the archive before deleting their database rows. Any failed file move leaves that attachment's rows untouched. On a failed transaction the files are moved back.

## Safety notes

- **Quit Messages before removing an attachment.** The app refuses to change the database while Messages is open and offers a "Quit Messages" button.
- **Messages in iCloud:** deletions may sync to your other devices. This is stated in the confirmation dialog; the app does not itself talk to iCloud.
- Duplicate collapse is non-destructive: it never deletes a file or a database row.
- The removal path edits `~/Library/Messages/chat.db` directly, using the same three tables Apple's UI uses (`attachment`, `message_attachment_join`, `chat_message_join`). It is an alpha: keep the automatic backup.
- "Exact duplicates" means byte-for-byte (SHA-256) after grouping by file size. Similar-but-different files are not touched.
- Files not on this Mac (iCloud stubs or manually deleted files) are shown as **Not on this Mac** and can still have their orphaned rows removed.
- Removing an attachment removes it from every chat that references that attachment row.

## Project layout

```
Sources/MessagesDietCore/   reading, hashing, clone dedupe, remove/undo (tested library)
Sources/MessagesDiet/       SwiftUI app
Sources/FileProbe/          tiny C probe: F_LOG2PHYS (detects files that already share blocks)
Tests/                      XCTest fixture + tests
Resources/                  Info.plist, AppIcon.icns, AppIcon-1024.png
scripts/build_app.sh        build + sign + zip + dmg
scripts/make_demo_data.py   synthetic chat.db for safe testing
scripts/make_icon.py        regenerates the icon
index.html, first-launch.html, styles.css, assets/, download/   landing page (repo root, GitHub Pages)
QA-REPORT.md, QA/shots/     QA notes and screenshots
dist/                       built app, zip, dmg (created by the build)
```

## Known limits / next steps

- No licence check / payment link yet. The website in this repo root is the download page.
- No Developer ID / notarisation yet (see above).
- English only.
- Only reads the local Messages database; no iPhone, no WhatsApp, no Mail.
- No near-duplicate detection (perceptual images etc.) — exactly equal bytes only.
- On macOS versions where the database schema differs, the app errors instead of guessing.
