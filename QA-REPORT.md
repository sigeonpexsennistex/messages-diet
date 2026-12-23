# QA report — Messages Diet 0.2.0 (Pro toolkit build)

22 Dec 2026 · macOS 27.3 (26C5035r), arm64 · build 0.2.0 (10)

Artifacts:

- DMG `e0ecd508f386c8a248a775e07b4b595470dae5910db8952f5f481530eb2e567e`
- ZIP `ab0b689e34a2a8ee5beaafb1379d1fd5c68244891269d53ebdb5574fec64d534`

**Result.** The planned Pro tools are built into 0.2.0: attachment search, type/age/size filters, “select matching” bulk actions, clear-all-in-chat, a full removal History with per-batch Restore, an archive browser with Quick Look, and CSV/HTML storage report export. 19/19 automated tests pass. **There is still no license gate or checkout** — everything is unlocked in this preview, so the $10 Pro tier is not switched on yet.

The previous build’s report (Gatekeeper, real-chat.db mirror, triggers) is [QA-REPORT-0.1.8.md](QA-REPORT-0.1.8.md).

## Automated tests — 19/19 pass

```
$ swift test --disable-sandbox --scratch-path .build   (19:50:41 local)
Executed 19 tests, with 0 failures (0 unexpected) in 0.409 (0.411) seconds
```

New tests: attachment type classification and combined type/search/age/size filters; CSV quoting and HTML escaping/report shape; `allRemovals()` keeping multiple batches and `undo(_:)` restoring an older one.

## New Pro tools — exercised on a large synthetic demo

Demo: 7 files · 1.29 GB · 3 conversations (three 380 MB videos, two 42 MB photos, one 5 MB PDF, one missing file); photo/PDF dates set to 400/800/2000 days old.

| Feature | Result |
|---|---|
| Photos filter | `Showing 1 of 3`; only the HEIC row; `Select matching` enabled |
| Photos + Older than 1 year | `Showing 1 of 3`; old photo only |
| Select matching → Remove 1 | confirmation → `Remove 1 attachment` → “Removed 1 attachment”, 6 files, header 1.24 GB |
| Select all (no filter) → Remove 2 | “Removed 2 attachments”, 796.9 MB archived, 4 files, 2 conversations (empty chat auto-drops out) |
| History | two batches listed: 2 attachments · 796.9 MB; 1 attachment · 44 MB |
| Restore older batch | “Removal undone — Restored 1 attachment record and 1 file … Everything is back where it was.” 5 files; newer batch remains removed and is the only one left in History |
| Archive file list | `Files (1)` expands to the archived file with Quick Look and Reveal |
| Quick Look | panel opened the archived HEIC; with a valid HEIC swapped into the synthetic demo the image rendered |
| Report menu → CSV | “Report saved”; 6 CSV rows × 9 columns parsed; quotes escaped |
| Report menu → HTML | “Report saved”; self-contained HTML, 2 tables, print CSS |

The tests write via the `MESSAGES_DIET_REPORT_DIR` environment hook so they exercise the real report generator and save path without driving a save dialog. The in-app NSSavePanel branch compiles but was not driven in this pass.

The demo was left with two removal batches in its support directory. A synthetic “message is open” prompt was exercised when Messages was running; choosing **Quit Messages** closed it and the removal continued. No real database was modified in this pass.

## Package

- `codesign --verify --deep --strict "dist/Messages Diet.app"` passes; ad-hoc signature.
- `hdiutil verify dist/MessagesDiet-0.2.0.dmg` → checksum VALID.
- Version 0.2.0 (10) in the app bundle.
- The Homebrew cask, site download links and SHA256SUMS were updated to 0.2.0.

## Still missing

- **Pro gating / payment.** All tools are free in 0.2.0; no checkout, license key or paywall.
- Existing known gaps from the 0.1.8 report still apply: undo partial failures, scan-time assumptions, zero-removal records, Messages-reopen race, installer SIGKILL, Gatekeeper Open Anyway click not exercised, macOS 14/VoiceOver not tested.

## Final Homebrew install check (19:52)

- After publishing, removed the old 0.1.8 app, untapped the repo and cleared its Homebrew trust entry. Ran the exact README one-liner while Gatekeeper was on.
- Exit 0. Installed `0.2.0` (build 10), no quarantine attribute, and auto-opened the app at the Full Disk Access screen. Homebrew printed its normal auto-update/CLT messages but the install completed.
- Full Disk Access was not re-granted on this fresh install (the user had skipped it earlier); the features were exercised just before on the same 0.2.0 source build with a synthetic demo.
