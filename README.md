# Messages Diet

**Free up space in Messages without losing a single message.**

Messages Diet is a small Mac app that looks at the photos, videos, GIFs and files attached to your Messages. It shows which conversations are using the most space, finds exact duplicate files, and lets you archive or remove the attachments you no longer need. Your message text stays where it is.

[Download for macOS](https://sigeonpexsennistex.github.io/messages-diet/) · [Install guide](https://sigeonpexsennistex.github.io/messages-diet/first-launch.html) · [Releases](https://github.com/sigeonpexsennistex/messages-diet/releases)

![Messages Diet dashboard](https://sigeonpexsennistex.github.io/messages-diet/assets/app-main.png)

## Install with Homebrew — one command

If you use [Homebrew](https://brew.sh), this installs Messages Diet in Applications and opens it. No Gatekeeper prompt:

```sh
brew tap sigeonpexsennistex/messages-diet && brew trust --cask sigeonpexsennistex/messages-diet/messages-diet && brew install --cask messages-diet && open "/Applications/Messages Diet.app"
```

## Install from the DMG

1. [Download the DMG](https://sigeonpexsennistex.github.io/messages-diet/download/MessagesDiet-0.3.0.dmg) and open it.
2. Press **Command + Shift + .** in the DMG window to show the hidden app. Drag **Messages Diet** into Applications.
3. Open it. macOS will say it can’t verify the app: click **Done**, then go to **System Settings → Privacy & Security → Open Anyway**, authenticate, and click **Open Anyway** again.
4. Open Messages Diet from Applications.

That approval only happens once. The [first-launch guide](https://sigeonpexsennistex.github.io/messages-diet/first-launch.html) has pictures.

## First launch

Messages Diet needs permission to read your Messages database.

1. Click **Open Full Disk Access** in the app.
2. Turn on **Messages Diet** in System Settings.
3. Come back and click **Try Again**.

Quit Messages before removing an attachment. The app also reminds you.

## What it does

- **Shows the heavy conversations.** Each chat is ranked by the size of its attachments, with the biggest files listed.
- **Collapses exact duplicates.** If the same file appears more than once, the copies are replaced with links to one copy, so every message still opens and the extra space is freed.
- **Archives attachments you don't need.** A backup of `chat.db` is made first and the file is moved to the archive. The message text stays. The last removal can be undone.
- **Shows unlinked attachments.** Files whose message link is gone still get a place in the list, so they aren't lost.

Everything stays on your Mac. The app has no accounts and no analytics. The one network request it makes is the Pro license check with Gumroad.

## Price

The base app is free. **Pro is a one-time $10 unlock.** No subscription and no account.

[Buy Messages Diet Pro →](https://sigeonpex.gumroad.com/l/messages-diet-pro)

| | Free | Pro — $10 once |
|---|---|---|
| Rank conversations by attachment size | ✓ | ✓ |
| Browse attachments: name, size, date | ✓ | ✓ |
| Scan for exact duplicates + see reclaimable space | ✓ | ✓ |
| Unlinked attachments | ✓ | ✓ |
| Collapse exact duplicates (APFS clones) | | ✓ |
| Remove attachments + Undo | | ✓ |
| Bulk select by type, age or size; clear all attachments in a chat | | ✓ |
| Search and filter photos, videos, GIFs, documents and old files | | ✓ |
| Full removal history: restore any earlier batch, not just the last | | ✓ |
| Archive browser with Quick Look | | ✓ |
| Storage report export: CSV + printable HTML | | ✓ |
| Every 1.x feature | | ✓ |

The free app shows you where the space went. Pro does the cleanup — in bulk, safely, and more than once. Gumroad emails your license key after checkout; enter it from **Unlock Pro — $10** in the app to turn Pro on for this Mac. Messages Diet checks the license with Gumroad when you activate it and at launch.

## Good to know

- Before removing anything, Messages Diet saves a copy of `chat.db` and moves the chosen files into `~/Library/Application Support/MessagesDiet/Archive/`. That archive stays on the same disk, so the space comes back when you clear it. **Messages Diet → Show Backups and Archive Folder** opens it.
- Exact duplicates only: files are compared byte for byte. Similar-looking photos are not touched.
- macOS 14 or later, Apple silicon only. This build is signed ad-hoc and not notarised; that is why Gatekeeper asks once.
- On first removal, you must quit Messages. Duplicate collapsing does not need Messages closed.

## Build and test

```sh
swift test --disable-sandbox --scratch-path .build
./scripts/build_app.sh
```

The source is in `Sources/` and `Tests/`. [QA-REPORT.md](QA-REPORT.md) has the test results and known gaps. The website lives in this repository root and is published at [sigeonpexsennistex.github.io/messages-diet](https://sigeonpexsennistex.github.io/messages-diet/).
