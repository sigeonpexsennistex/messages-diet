# QA report — Messages Diet 0.3.0 (Pro license gate)

23 Dec 2026 · macOS 27.3 (26C5035r), arm64 · build 0.3.0 (11)

Artifacts:

- DMG `cc04f4033217e68aee41676cc8690978f59ab1cef01ca4a40a7b3af1cf9094b1`
- ZIP `27ed65524ca91869717edd181406844a091b8cca9ea1ef4b5b8b1e665470a6c8`

**Result.** 0.3.0 gates the Pro tools behind a one-time $10 Gumroad license. The free app still ranks conversations, lists attachments and finds exact duplicates. Collapsing, removing, undo, bulk select, search and filters, the removal History / archive browser and report export need a license.

**Public.** The Gumroad product is published. `Unlock Pro — $10` and the site's `Buy Pro — $10` button open https://sigeonpex.gumroad.com/l/messages-diet-pro. The 0.3.0 site, the Homebrew tap and the GitHub release v0.3.0 are live.

**Manual QA, 26 Dec 2026.** Run on the 0.3.0 build with demo data in `/tmp/md-qa-demo`, isolated from the real Messages database. Passed: free state locks (filters, removal, History, report export paywall), Pro sheet, Buy Pro opens the Gumroad page, real Gumroad test purchase (ZIP 94104, no charge), real licence activation, conversation and attachment search, Type/Age/Size filters, Remove 1 selected with backup and archive, Undo, History batch with Files / Quick Look / Restore, duplicate find and collapse, CSV and HTML report export, Rescan, Remove License re-lock, invalid key error, and launch re-check on relaunch. Gumroad `uses` stayed 0.

## Automated tests — 36/36 pass

```
$ swift test --disable-sandbox --scratch-path .build   (23 Dec, 00:29 local)
MessagesDietCoreTests: 30 tests, 0 failures   (19 existing + 11 license tests)
MessagesDietAppTests:   6 tests, 0 failures
```

- `Tests/MessagesDietCoreTests/LicenseTests.swift` — request shape (POST, form-encoded `product_id`, `license_key`, `increment_uses_count=false`), valid purchase parsing, Gumroad `success:false` message, refunded / chargebacked / disputed rejection, dispute-won still valid, other-product rejection, empty key, network / non-JSON server failure is `unavailable` not `invalid`, license store round-trip with 0600 permissions, corrupt file reads as no license.
- `Tests/MessagesDietAppTests/AppGateTests.swift` — without a license, remove, collapse, report export and undo all open the Pro sheet and change nothing; a stored license unlocks them without a prompt; activating a valid key saves the license; an invalid key leaves the app free; the launch re-check revokes a refunded license; a network failure keeps the licence.

## Gate

| Free | Pro — $10 once |
|---|---|
| Rank conversations by attachment size | Collapse exact duplicates |
| Browse attachments: name, size, date | Remove attachments + Undo |
| Scan for exact duplicates and see reclaimable space | Bulk select by type, age or size; search and filter |
| Unlinked attachments | Full removal history + restore any batch |
| | Archive browser with Quick Look |
| | CSV / printable HTML storage report |

The gate is at the action, not just the button: `AppModel.remove`, `collapseDuplicates`, `undo` / `undoLastRemoval` and `exportReport` each call `requirePro` before doing anything. Free users see the filter bar and selection controls replaced by a short "part of Pro" line, a locked History tab, and `Unlock collapsing — Pro` on duplicate results.

## Licence flow checked by screenshot

- `QA/shots/07-pro-sheet.png` — Pro sheet: feature list, **Buy Pro on Gumroad — $10**, licence-key field and Activate.
- `QA/shots/08-free-state.png` — free state: `Unlock Pro — $10` in the header; filters, selection and removal hidden.
- `QA/shots/09-pro-active.png` — Pro state: `Pro` in the header; filter bar, Select all and Remove selected are back.

These were the debug build on the synthetic 1.29 GB demo. The Pro-active screenshot used a temporary QA-only injected licence stub; it was reverted and the full test suite re-run afterward. A real Gumroad test purchase was later completed and activated in the app; that test sale used Gumroad's creator test mode and took no money.

## Licence verification behaviour

- `POST https://api.gumroad.com/v2/licenses/verify` with `product_id=MI-vHXRKDoH9lta0WigFPQ==`, the trimmed key, and `increment_uses_count=false`. Checking at launch does not burn a use.
- Accepts only `success:true` with a purchase that is not refunded, chargebacked or in an unresolved dispute.
- `success:false` is invalid; network errors, HTTP 429 and non-JSON responses are `unavailable` and keep the stored licence.
- Accepted licence saved to `~/Library/Application Support/MessagesDiet/license.json` (0600, folder 0700), re-checked at launch, cleared on a Gumroad rejection. `Remove License from This Mac` clears it.
- The app's only network request is this licence check.

## Build

- `codesign --verify --deep --strict "dist/Messages Diet.app"` passes; ad-hoc signature.
- `hdiutil verify dist/MessagesDiet-0.3.0.dmg` → checksum VALID.
- Version 0.3.0 (11) in the app bundle. DMG, ZIP and `download/SHA256SUMS.txt` updated.
- The DMG step needed a one-shot wider sandbox permission for `newfs_hfs`; the first pass wrote the ZIP only.

## Still missing

- **Real paid sale not run.** The product is published and a Gumroad test purchase passed, but no real card charge has been made.
- **Signing.** The app is ad-hoc signed, not notarised. Only an Apple Development certificate is on this Mac, so Gatekeeper will warn buyers until a Developer ID is available.
- **Offline launch and refund revocation** are covered by automated tests only, not by hand.
- Previously known gaps from the 0.2.0 report still apply: undo partial failures, scan-time assumptions, zero-removal records, Messages-reopen race, installer SIGKILL, Gatekeeper Open Anyway click not exercised, macOS 14/VoiceOver not tested.
