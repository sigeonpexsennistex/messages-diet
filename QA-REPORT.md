# QA report — Messages Diet 0.1.8

22 Dec 2026 · macOS 27.3 (26C5035r), arm64 · build 0.1.8 (9)

Artifacts tested:

- DMG `7609b1f1cc1c1f841f4560fbf5988f0ae7899aadfcdf904b40b9cc6fae8ec299`
- ZIP `023829424d21e867ec0e89a8794a33f6cb4285a41bd726e35a355e4002961515`

**Bottom line.** 16/16 automatic tests pass. I turned on Full Disk Access for DeepSeek Harness and Messages Diet, then tested against a mirrored copy of your actual `chat.db` (283 messages, 2 chats, 19 attachments). That exposed a real state bug: all 19 attachment rows have no message link, so 0.1.7 showed “No attachments in Messages” under a header that counted 19 files. 0.1.8 puts them in an **Unlinked attachments** group. I removed one and undid it on the mirror, and collapsed duplicates there. Gatekeeper was turned on and the direct-download block was tested; the Homebrew tap route was added and worked with Gatekeeper on.

## 1. Automatic tests — 16/16 pass

```
$ swift test --disable-sandbox --scratch-path .build   (13:35:46 local)
Executed 16 tests, with 0 failures (0 unexpected) in 0.347 (0.349) seconds
```

New in this round: orphan attachments group and removal; previous core coverage remains (snapshot, duplicates, collapse, removal, undo, missing files, BLOB/extra columns, real-schema triggers, cache flag, tombstone cleanup, rehash guard).

## 2. Real database

The shell could not read `~/Library/Messages/chat.db` even under the DSH `danger-full-access` file policy — that policy is not macOS Privacy. After granting **DeepSeek Harness.app** Full Disk Access in System Settings, `sqlite3` returned: 283 messages, 19 attachments, 2 chats, **0** `message_attachment_join` rows, all `cache_has_attachments = 0`. All 19 files exist (17 in `Attachments`, 2 in the MobileSMS temp container); their actual total is 17.35 MB.

What 0.1.7 showed on that state:
`17.4 MB in Messages attachments`, `0 conversations with attachments · 19 files`, then **“No attachments in Messages — Every conversation is free of attachments.”** The 19 files could not be reached from the Conversations tab.

In 0.1.8:
- the list contains **Unlinked attachments** (19 attachments · 0 messages) with a note that those rows have no message link.
- On a SQLite-backup mirror (not the live DB): selected one 2.9 MB unlinked attachment → Remove → success alert → header 18 files; archive, backup and removal record were written; Undo → 19 files. SQLite counts after undo: 19 attachments, 0 tombstones, 0 links.
- Duplicates on the mirror: **3 duplicate groups · 8.8 MB reclaimable · 12 same-size files**; Collapse dialog said **Collapse 9 duplicate files**; alert said cloned 9, estimated 8.8 MB; after OK, “Duplicates already share storage / Nothing more to reclaim”. 17 mirrored `Attachments` files hashed against the originals after collapse: 0 mismatches.
- `du -sk` of the mirror stayed 24,832 KB before and after the collapse (APFS clones are counted per file); the reclaim figure is an estimate, not a measure of free space.
- The installed `/Applications/Messages Diet.app` 0.1.8 now opens the real database: after Try Again the screen showed the Unlinked attachments group. See `QA/shots/04-real-installed-0.1.8.png`; both Full Disk Access switches on are in `05-full-disk-access-on.png`; the prior UI is in `01-main.png`, `02-duplicates.png`; real duplicate results in `03-real-unlinked-duplicates.png`.

Note: the live `chat.db` was only read. Removal and collapse were done on the QA mirror and its copied attachments.

**Important for updates:** after installing 0.1.8 over 0.1.7, the `Messages Diet.app` Full Disk Access switch went back to off (ad-hoc signature / changed binary). I flipped it on again; that produced one Touch ID/password sheet (the user approved it). Expect a re-grant after an ad-hoc update. `DeepSeek Harness.app` stayed on.

## 3. GUI pass (synthetic database)

| Case | Result |
|---|---|
| Launch on demo DB (7 files, 14.8 MB, 3 chats) | header, chat list, default chat detail all right |
| Search "week" → 1 row; "zzz" → "No conversations match."; clear → all rows | pass |
| Choose `+15550142` | detail becomes 3 messages · 3 attachments · 5.4 MB; list shows 3 files |
| Select all → Clear selection → Clear | label and “Remove 3 selected…” follow correctly |
| Remove one attachment → confirm → “Removed 1 attachment” → 6 files; Undo last removal | pass |
| Undo: “Removal undone” → 7 files | pass |
| Duplicates: 2 groups · 9.4 MB reclaimable · 5 same-size files | pass |
| Collapse confirm → “Cloned 2…” → OK → already share storage | pass |
| Remove after a duplicate scan → Duplicates tab returns to Find (no stale groups) → fresh scan 2 groups · 5.2 MB · 4 files | pass (broken before) |
| Rescan clears duplicate state; Find Duplicates then shares-only state | pass |
| Messages running: remove → “Quit Messages first”; Not now leaves data unchanged; Quit Messages quits Messages and removal finishes | pass |
| Quit and relaunch after removal: 6 files + Undo; undo → 7 | pass |
| Missing DB: access page, Try Again, Open Full Disk Access opens the right Settings pane | pass |
| Menu bar contains Show Backups and Archive Folder, Rescan Messages | present (not invoked) |
| 20 × launch/quit, 1 s | 20/20 alive after 1 s; startup smoke only |

## 4. Package and installer

- `codesign --verify --deep --strict "dist/Messages Diet.app"` passes; ad-hoc signature.
- `hdiutil verify dist/MessagesDiet-0.1.8.dmg` → checksum VALID.
- ZIP: `Install Messages Diet.command` 0755; `Info.plist` 0644.
- DMG window shows only Install Messages Diet.command; app and Read Me are hidden.
- Ran the 0.1.8 installer from its DMG: copied to `/Applications`, quarantine flag gone, opened the app; Info.plist reads 0.1.8.
- 0.1.8 itself was installed while no app was running. Earlier in the session the same installer with the app running closed and replaced it.
- Site downloads and SHA256SUMS match these files; GitHub Pages serves 0.1.8.

### Gatekeeper on (tested after the package pass)

- Switched Privacy & Security → Allow applications from from **Anywhere** to **App Store & Known Developers**. `spctl --status` → `assessments enabled`.
- Browser-style quarantined copy of the 0.1.8 DMG: macOS blocked both **Messages Diet.app** and **Install Messages Diet.command** with “Apple could not verify … Not Opened”. The installer never runs, so it cannot clear the quarantine flag. The installed `/Applications` copy (quarantine flag already gone) still opens.
- After dismissing the dialog, Privacy & Security showed **“Messages Diet.app” was blocked to protect your Mac** with an **Open Anyway** button. The button was not clicked in this test.
- **Homebrew route added:** [sigeonpexsennistex/homebrew-messages-diet](https://github.com/sigeonpexsennistex/homebrew-messages-diet) (`brew tap sigeonpexsennistex/messages-diet && brew install --cask messages-diet`). Homebrew 7 adds its own quarantine flag, so the cask has a postflight that clears `com.apple.quarantine` from the installed app. After `brew reinstall --cask` the app had no quarantine, opened with Gatekeeper on and no prompt, and showed the real Unlinked attachments data.
- Site and README install instructions rewritten: Homebrew first; DMG needs one Open Anyway approval. The README text bundled inside the already-built 0.1.8 DMG still has the earlier one-double-click wording (DMG not rebuilt).

## 5. Defects found and fixed during this pass

| Defect before the fix | Regression test / re-test after |
|---|---|
| Real 27.3 `chat.db` has attachment delete triggers that call Messages-only SQL functions; `DELETE FROM attachment` would throw “no such function” | registered the two SQL functions; real-schema trigger test; deleted + undid a real mirrored attachment successfully |
| `duplicateResult` survived removal / reload / undo and offered stale “Collapse all” groups | snapshot changes invalidate it; scan token drops late results; GUI re-tested |
| Missing/unprobeable duplicate made collapse silently clone nothing then claim already shared | collapse uses remaining files and reports errors; two tests |
| Clone could overwrite a file changed after the scan | SHA-256 re-check before clone; test keeps changed bytes |
| Empty BLOB bound as NULL; text with NUL truncated | fixed binding/reading; round-trip test |
| “Space now free” was false; files stay in the archive, plus chat.db backup | wording now says archive; reclaim labelled Estimated |
| “1 conversations”, “1 files”, “1 attachments” | plural forms fixed |
| Info.plist / resources were 0600; README claimed Intel via Rosetta | build chmod; README says Apple silicon |
| remove/undo/collapse could run while a reload reads | guards added |
| 19 real orphan attachments counted but unreachable; UI said “No attachments in Messages” | 0.1.8 adds the Unlinked attachments group; test + real mirror run |

## 6. Known gaps after this pass (not fixed)

- **Undo partial failures.** If an original file already exists at undo time (or a restore fails), the row is still reinserted and the alert still reports success; the record is retired. Not exercised.
- **Scan-time assumptions.** Removal trusts scan-time `existsOnDisk`/IDs. A file deleted or created between scan and removal can be mishandled.
- **Empty removal / failed undo-record write.** A zero-removal record can shadow an earlier real undo; a failed record write still says undo is available.
- **Concurrency.** Messages is checked once before the backup; reopening it during a long removal is not handled.
- **Installer** SIGTERMs/SIGKILLs an open app without checking whether a removal is mid-flight.
- **Gatekeeper Open Anyway click** not completed; the dialog and button were observed. macOS 14, VoiceOver, `Show App in Finder`, invoking the two menu commands, and a 150-cycle burn-in are not tested (20 one-second launches only).
- Ad-hoc updates reset the app's Full Disk Access toggle; there is no in-app explanation of that yet.

## 7. Final post-rename check (17:25–17:26)

- GitHub login is now `sigeonpexsennistex`; site at https://sigeonpexsennistex.github.io/messages-diet/ returns 200 and all references were updated (site, README, cask, git remotes, repo homepage).
- From a clean state — app absent, no tap, no trust entry, Gatekeeper on — this exact single shell line exited 0:
  `brew tap sigeonpexsennistex/messages-diet && brew trust --cask sigeonpexsennistex/messages-diet/messages-diet && brew install --cask messages-diet`
  It installed `/Applications/Messages Diet.app` (no quarantine attribute) and **opened the app automatically** at the Full Disk Access first screen. No Gatekeeper dialog.
- Homebrew 7 now requires `brew trust` for a non-official tap after the rename; the command above includes it and it was run with the trust entry removed first.
- The user chose to skip the Full Disk Access grant on this final pass, so the app stayed on the access screen. The real-data flow (Unlinked attachments, removal, undo, duplicates) had already been exercised earlier while Full Disk Access was on (sections 2–4); this pass did not re-grant it.
- Synthetic-data UI smoke on the reinstalled app: `3 conversations with attachments · 7 files`, 14.8 MB; Duplicates: 2 groups, 9.4 MB reclaimable, 5 same-size files.
- `swift test` at 17:25:59: `Executed 16 tests, with 0 failures (0 unexpected) in 0.357 (0.359) seconds`. codesign strict verification passes; DMG checksum VALID; shipped DMG SHA-256 still 7609b1…e8c299.
