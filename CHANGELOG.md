# Changelog

All notable changes to SaneClip will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/), and this project adheres to [Semantic Versioning](https://semver.org/).

---

## [Unreleased]

## [2.3.32] - 2026-12-30

- On iPhone and iPad, a clip still waiting to upload is sent after you close and reopen the app.
- On iPhone and iPad, a clip you delete no longer comes back at the next refresh.
- On iPhone and iPad, a clip deleted on another device is removed even if the app closes before it finishes.
- When iCloud storage is full, waiting clips stay queued and Sync settings show an error. SaneClip tries again when you choose Sync Now or next open the app.
- A picture that can't be opened no longer drops out of the upload queue while sync reports success.
- SaneClip asks you to unlock before importing settings that would delete older clips.
- On the Mac, copying a damaged or empty picture no longer makes the app quit. SaneClip skips the picture.
- A Shortcut that asks for a negative number of clips gets an empty list instead of quitting the app.
- On Setapp, Report a Bug opens an email draft to SaneApps support instead of a public GitHub page.

## [2.3.31] - 2026-12-29

- Sync settings have a new Sync Now button. It tries to send your waiting clips to iCloud and checks for new ones right away.
- Large pictures can now sync. Before, a picture over about 700 KB could fail to reach iCloud. SaneClip now sends a smaller copy when it can, and the original stays on the Mac where you copied it.
- When you sync by hand, a clip that can't be sent no longer stops new clips from arriving. If a clip is still waiting afterward, Sync settings say so with an error.
- If you turn off or reset sync while it is running, it now stops right away.
- Large pictures that failed to sync before this update aren't sent again automatically. Text over about 1 MB still can't sync.

## [2.3.30] - 2026-12-26

- Ending your trial or losing access to your license no longer cuts your history down to 50 clips.
- If the trial ends while SaneClip is open, it keeps saving clips until you quit. You need Pro when you reopen it. At 50 clips or more, each new distinct clip can replace the oldest unprotected one. Pinned clips, clips in the Paste Stack and clips waiting to upload stay put. If all older clips are protected, the new clip stays too. App Store Basic uses the same replacement rule.
- History encryption and the Touch ID lock stay on after your trial if you enabled them. This includes encryption before iCloud uploads and the history lock in Shortcuts and URL commands. Turning on either protection clears saved widget previews.
- With the Touch ID lock on, SaneClip now asks you to unlock before exporting history from Settings. If you unlocked in the last 30 seconds, it won’t ask again.
- The Touch ID lock now covers the Snippets tab in Settings. Click Unlock when you see “Snippets are locked”. The tab locks again when you leave it or switch apps. If you’re adding or editing a snippet, it waits until you close that window.
- Whether the lock is on or off, SaneClip asks once before importing settings that would turn off the Touch ID lock, history encryption or password detection, or remove an app from your exclusion list. If you decline, nothing changes. If the file only adds excluded apps, SaneClip won’t ask.
- SaneClip keeps iCloud uploads queued while your Keychain is temporarily unavailable. It protects clips waiting for their first upload when you turn on sync. With History Encryption on, your other devices can’t open clips synced from this Mac yet.
- If SaneClip still can’t open your history or snippets file after retrying, it leaves the file in place and warns you. New items may be lost when you quit.
- SaneClip tells you if it can't save the change when you turn on history encryption or restore a backup.
- New history backups include available pictures and pins. Replace All asks whether to keep your current pins. Older backups lack picture data and pin order.
- If a backup contains a damaged picture, SaneClip restores everything else and tells you.
- Copying the same text again keeps its title, tags, collection, note and pin. Copied tables keep blank cells and the text around them.
- Turning on history encryption now also encrypts previously saved pictures. SaneClip warns you if any still need encryption.
- An old pin past the history limit no longer causes repeated saves. Clear History in the menu asks first.
- Arrow keys keep working when you resize the history window. You can quit with a sheet open, such as the clip editor.
- When you open SaneClip from Downloads, it now shows you how to move it to Applications and keeps working.
- The direct Mac app no longer sends usage counts to SaneApps. The Setapp edition still tells Setapp when the app is in use.

## [2.3.29] - 2026-12-16

This update strengthens security checks when SaneClip installs updates on your Mac. It applies to the direct download.

## [2.3.28] - 2026-12-16

Recover a sample address, fill in a saved reply and read text from an image. See how to exclude apps from your history. If checkout is interrupted, you can try again.

## [2.3.27] - 2026-11-17

License checks are more reliable. A problem on the license server can no longer lock an app you paid for.

---

## [2.3.26] - 2026-10-09

Keeps image previews small in memory, and still opens the original picture when you paste. Keeps the original of a pinned picture when synced history is trimmed.

---

## [2.3.25] - 2026-09-08

Keeps a paid unlock in place after an update, so you do not have to enter your license key again.

---

## [2.3.24] - 2026-09-08

Nine-tab Settings, on-device Rewrite and Summarize, and clearer license recovery.

---

## [2.3.23] - 2026-07-28

Keeps image history lighter in memory by storing thumbnails in RAM and loading full originals only when needed. Also cleans up leftover Sparkle updater helpers after automatic update checks.

---

## [2.3.22] - 2026-07-24

Adds optional on-device Rewrite, Summarize, and Extract Key Points actions for text clips. They require macOS 26 or later, an eligible Apple Intelligence Mac, Apple Intelligence enabled, and the on-device model ready. Results open in a private preview with explicit Copy or Cancel controls and never replace clipboard history.

Prevents Developer ID, Debug, App Store, and Setapp builds from monitoring the clipboard at the same time.

---

## [2.3.21] - 2026-07-18

Improves direct-license validation so the SaneApps Bundle activates SaneClip Pro for valid direct Mac purchases.

---

## [2.3.20] - 2026-07-09

Fixes keep-open fixed history pastes so the next selected clip goes back into the app you were using instead of landing in SaneClip or doing nothing.

---

## [2.3.19] - 2026-07-06

Improves fixed history focus after keep-open paste and direct update reliability for older installs.

---

## [2.3.18] - 2026-07-06

Improves narrow history row resizing, keeps hover metadata and actions stable across window shapes, and tightens Paste Stack controls so compact rows stay readable.

---

## [2.3.17] - 2026-07-06

Fixes history keep-open paste reliability, preserves Merge Queue selections after reopening history, keeps Pause Capture countdowns refreshed while idle, and removes direct-store update/donation UI from App Store and Setapp builds.

---

## [2.3.16] - 2026-07-04

Important update to onboarding, licensing, and reliability. Recommended for all users.

---

## [2.3.15] - 2026-07-04

- Tightens keep-open history focus handoff so the floating history panel is ordered out before paste is attempted.
- Keeps Merge Queue selections and counts through floating/fixed history window reopen and mode switches until you clear or merge them.
- Keeps the Pause Capture countdown updating while the pasteboard is idle.
- Only plays the paste-success sound after the simulated paste succeeds.

## [2.3.14] - 2026-07-04

- SaneClip now makes sure it only ever runs as one copy. Two copies at once would both watch the clipboard and fight over your history, so a duplicate launch quietly steps aside and brings the running one forward.
- The Pro Paste Stack can now build itself as you copy: turn on "Record copies" (in the stack panel, or Edit ▸ Record Copies to Paste Stack / ⌘⇧R) and everything you copy is added to the stack in order, ready to paste back one after another. It stays a fully editable, reorderable list, and is capped so it can't grow forever. Clips in the stack are kept even as older history scrolls off, so a stack you built by copying is still there after a restart.
- History rows now show which app each clip came from, right next to when it was copied ("Safari · 2m ago"), instead of leading with a word and character count. The count is still there on hover.
- The Pro floating history window now opens a live preview beside the list when it's wide enough: the full clip plus its source app, type, when it was captured, how often it's been pasted, and its collection, tags, and note — with Paste, Plain Text, and Pin right there.
- The empty history window now keeps the search field at the top instead of floating it into the middle.
- Colors in the history window now follow one consistent meaning each: blue for actions, amber for pinned, green for pasted, yellow for Pro, teal for merge, and violet for the paste stack — so a color always tells you the same thing.
- The bottom of the history window is now a fixed bar — item count on the left, Settings and Smart Clear on the right, always in the same place — with merge and paste-stack controls appearing in a band just above it only when you're using them.
- Routine "you're up to date" update checks no longer show up as errors in diagnostics.
- The bottom toolbar collapses to a single clean row when there's nothing queued, instead of showing an empty paste-stack chip.
- Moves the merge queue and paste stack controls to their own footer row, so the horizontal scrollbar can no longer cover `Clear Queue` at narrow widths.
- Fixes the Pro floating history window closing when you click its own title bar, search field, filter, or pause controls; only clicks truly outside the window close it now.
- Adds a Pro pin button beside history search to keep the history window open after pasting — and the setting (renamed "Keep history window open after pasting") now also applies to normal history pastes, not just the paste stack.
- Keeps the floating history window (and your in-progress edit) open while an Edit, Smart Clear, or preview sheet is showing, even when the sheet extends past the window edge at small window sizes.
- The floating history window now stays non-activating while still accepting row clicks, so the first click on a clip works and the synthetic paste goes back into the app you were using instead of into SaneClip.
- Keep-open mode no longer hides and reopens the floating history window after paste, which removes the visible flicker.
- Fixes pinned clips being lost once your history filled up: a pinned item (and, for an image, its saved copy) could be dropped and quietly unpinned when it aged past your history limit. Pinned clips are now always kept, no matter how much you copy.
- Select several clips (the merge-queue selection) and delete them all at once with a new Delete button, instead of removing them one by one.
- Hover/drag tracking around history rows is wider and less fussy, so row affordances are easier to hit.
- New Pro rule "Strip trailing newline" drops just the final newline from copied text, so pasting a command into a terminal no longer runs it on its own — while keeping your indentation and blank lines intact.
- The "Strip URL tracking parameters" rule now catches many more trackers (Google Ads gbraid/wbraid, Microsoft, X, HubSpot, Mailchimp, and others), not just the common utm_/fbclid ones.
- History with many items from different apps scrolls more smoothly — source-app icons are now cached instead of looked up again for every row on every frame.
- When History Encryption or Touch ID history lock is enabled, SaneClip now clears widget and iOS app-group preview caches instead of keeping plaintext mirrored clips for widgets or companion surfaces.
- Menus and app metadata are now localization-ready, with UI localizations staged for English, French, German, Spanish, Italian, Portuguese (Brazil), Japanese, Simplified Chinese, and Korean.

---

## [2.3.13] - 2026-07-02

- Keeps Edit Text Save and Cancel buttons visible while editing long clips.
- Makes Clipboard Rules switches update visibly as soon as they are clicked.
- Keeps the resizable floating history window correctly Pro-gated and closes it when you click outside it.
- Known issues, fixed in 2.3.14: the footer scrollbar could still cover `Clear Queue`, and clicks on the floating window's own title/search/filter/pause area wrongly closed it.

---

## [2.3.12] - 2026-07-01

A big history + window update:

- Clipboard history can now open as a free-floating, resizable window (Settings → General → Appearance → "Open history as a resizable floating window") that remembers its last size and screen position between launches.
- Drag clips straight out of the window into other apps (a subtle handle appears on hover); pinned items keep drag-to-reorder.
- Faster keyboard control: the selection now scrolls into view as you move, with Home/End and Page Up/Down to jump, `P` to pin the selected clip, and `Esc` to clear search/filters or close the window.
- Layout is solid at every size now — the bottom toolbar and the filter row no longer squash or clip on narrow widths, and clip badges stay visible.
- Quick-paste (⌘⌃1–9) hints now only show when they're accurate.
- History rows are now color-coded by source app for *every* app (Mac and iPhone/iPad), not just Apple apps — each source gets its own consistent color instead of everything defaulting to blue.

---

## [2.3.11] - 2026-06-22

Pro is now free to try for 14 days. Basic remains included after the trial.

---

## [2.3.10] - 2026-06-22

Pro is now free to try for 14 days. Basic remains included after the trial.

---

## [2.3.9] - 2026-06-06

Restores the visible iPhone clipboard save prompt, improves multi-clip paste saving, adds a Mac menu bar icon visibility setting that preserves app access, and updates Setapp/App Store signing readiness.

- Tightens the Setapp build entitlements by removing unused Apple Events and Sparkle review surface.

---

## [2.3.8] - 2026-06-06

Restores the visible iPhone clipboard save prompt, saves every current iOS pasteboard item SaneClip can access, improves image sharing, and aligns automation/privacy support copy with the shipped Mac and iPhone workflows.
- Clarifies that iPhone/iPad use explicit save, Share sheet, Shortcuts, and iCloud companion flows rather than silent background clipboard capture.
- Fixes iOS share extension image availability and keeps synced CloudKit uploads aligned with the History Encryption setting.
- Tightens public automation and privacy copy so customer-facing claims match the shipped URL scheme, App Intents, Shortcuts, and support flows.

---

## [2.3.7] - 2026-06-04

Keeps synced Mac clipboard text appearing on iPhone and iPad automatically while the companion app is foregrounded, without showing the local pasteboard save banner for iCloud-synced clips.
Improves settings and history-window structure without changing the customer workflow.

---

## [2.3.6] - 2026-05-21

Improves password protection so generated passwords copied from browser extensions are skipped when Protect Passwords is enabled.

---

## [2.3.5] - 2026-05-19

Fixes license-key paste reliability in activation and settings.

---

## [2.3.4] - 2026-05-12

Fixes Capture Text after the macOS screen picker by capturing the selected content through the picker-backed ScreenCaptureKit stream path instead of the still-image API path that could loop back into Screen Recording/TCC failures.
Migrates the unreliable legacy Command-Shift-V clipboard-history shortcut to Command-Shift-Control-Y and updates reset/docs copy to match.

---

## [2.3.3] - 2026-05-09

Improves startup reliability on macOS 15, fixes clipboard edit-save behavior, restores shortcut reset and snippet visibility fixes, and keeps App Store builds aligned with Apple review requirements.

---

## [2.3.2] - 2026-05-09

Fixes editing saved clipboard items, clarifies Capture Text from Screen permissions, adds visible snippet paste controls, and adds a reset action for the clipboard history shortcut.

---

## [2.3.1] - 2026-05-09

Fixes editing saved clipboard items, clarifies Capture Text from Screen permissions, adds visible snippet paste controls, and adds a reset action for the clipboard history shortcut.

---

## [2.3.0] - 2026-04-25

Adds the current direct-download and App Store release line with the refreshed Basic/Pro clipboard workflow, updated release packaging, and the latest iCloud/mobile companion polish.

---

## [2.2.15] - 2026-04-20

Makes pinning free on Mac so Basic matches the App Store promise and the iPhone companion.
Clarifies Pro upgrade messaging around organization tools while keeping advanced workflows in Pro.
Keeps the clipboard history popover pinned under the menu bar icon more reliably.
Improves the upgrade popup so license entry and dismissal behave cleanly.

---

## [2.2.14] - 2026-04-15

Aligns the Pro pricing copy across onboarding, history locks, snippets settings, and other Basic-to-Pro upgrade prompts so every upgrade surface shows the current $14.99 one-time unlock.

---

## [2.2.13] - 2026-04-09

Adds Smart Clear and true Unlimited history for Pro, restores the color-coded source indicators on iPhone and iPad, aligns the mobile UI with the approved screenshots, and improves older Mac update recovery.

---

## [2.2.13] - 2026-04-07

Restores the color-coded source indicators on iPhone and iPad, brings the mobile settings/history UI back in line with the approved App Store screenshots, and improves recovery for older Mac updater installs.

---

## [2.2.12] - 2026-04-03

Fixes iPhone iCloud sync recovery, adds manual iCloud sync reset and diagnostics, and refreshes the sync settings layout across Mac, iPhone, and iPad.

---

## [2.2.11] - 2026-03-29

Settings now use the shared SaneUI shell, the menu bar icon preview stays readable, and no-keychain builds keep the correct unlock state.

---

## [2.2.10] - 2026-03-16

Adds diagnostics-backed bug reporting on iPhone and iPad, and refreshes the latest sync and support improvements across the release line.

---

## [2.2.9] - 2026-03-11

Fixes the Excluded Apps Add App picker in sandboxed builds, restores import/export and PDF file panels, and improves keyboard navigation in history and settings.

---

## [2.2.7] - 2026-03-10

Fixes iCloud sync rollout and production schema issues, preserves local history more reliably when enabling sync, improves update reliability, and fixes edit-field keyboard shortcut handling.

---

## [2.2.6] - 2026-03-07

Improved iCloud sync bootstrap reliability across Mac, iPhone, and iPad. Fixed Excluded Apps picker behavior in Settings. Sample data now clears cleanly when real history arrives. Stability improvements.

---
## [2.2.5] - 2026-03-06

Fixes the direct-download sync release, cleans up onboarding layout, and hardens sync startup across builds.

---

## [2.2.4] - 2026-03-06

Improved iCloud sync setup across Mac, iPhone, and iPad. Fixed App Store metadata and review details. Reliability and stability improvements.

---

## [2.2.3] - 2026-03-04

Stability improvements, launch reliability hardening, and updated public feature coverage.

---

## [2.2.2] - 2026-02-27

Critical quality update: clearer onboarding, stronger permission reliability, robust Basic/Pro gating, and polished settings UX.

---

## [2.2.1] - 2026-02-27

Reliability and compatibility update. Improves license gating, update delivery, and setup stability.

---

## [2.1] - 2026-02-20

### Added
- **Secure webhook pipeline updates** — Improved validation and safer handling around webhook-triggered actions
- **Siri Shortcuts and widgets polish** — Better reliability and UX consistency across companion surfaces

### Changed
- **Update channel alignment** — Sparkle appcast now points to the 2.1 ZIP release artifact
- **Release metadata refresh** — Versioning and release notes aligned for 2.1 rollout

### Fixed
- **Stability fixes** — Multiple reliability fixes across clipboard flow and edge-case handling

---

## [2.0] - 2026-02-09

### Added
- **Cross-device sync** — iCloud-based clipboard sync between macOS and iOS
- **Smart paste modes** — Context-aware paste behavior for links, code, and standard text
- **Paste stack** — Queue-based multi-item paste workflow (FIFO/LIFO)
- **iOS companion app** — Mobile access to clipboard history with shortcuts/widgets

### Changed
- **Default paste behavior options** — Configurable default mode in settings
- **URL cleanup improvements** — Expanded tracking-parameter stripping rules

### Fixed
- **General quality improvements** — Reliability and UX refinements for history/search/paste flows

---

## [1.4] - 2026-02-03

### Security Enhancements
- **Keychain Integration** — All secrets (webhook keys, encryption keys) now stored securely in macOS Keychain
- **History Encryption-at-Rest** — AES-256-GCM encryption for clipboard history (enabled by default)
- **URL Scheme Confirmation** — Destructive commands (copy, paste, clear) require user confirmation
- **HTTPS Enforcement** — Webhooks must use HTTPS (localhost exempt for testing)
- **Seamless Migration** — Existing plaintext data auto-migrates to encrypted format on first launch

### Technical
- New `KeychainHelper` with Sendable conformance for secure credential storage
- New `HistoryEncryption` service using CryptoKit AES-GCM
- Enhanced `URLSchemeHandler` with command parsing and confirmation requirements
- App Store sandbox keychain-access-groups entitlement added
- 22 new security tests (47 total tests, all passing)

### Testing
- URL scheme security validation
- Keychain round-trip verification
- Encryption/decryption integrity checks
- HTTPS enforcement validation

---

## [1.2] - 2026-01-25

### Removed
- **iCloud Sync** — Removed CloudKit sync infrastructure pending Apple Developer provisioning resolution
- **End-to-End Encryption** — Removed encryption service (was for sync feature)
- **Sync Settings UI** — Removed sync settings panel from preferences

### Changed
- **100% Local** — All clipboard data now stays entirely on-device
- **Simplified architecture** — Reduced complexity by removing sync-related code

### Technical
- Deleted `CloudKitSyncService.swift`, `EncryptionService.swift`, `SyncSettingsView.swift`
- Updated entitlements to remove iCloud containers
- Distribution now via Cloudflare R2 (dist.saneclip.com)

### Note
iCloud sync may return in a future version once provisioning issues are resolved. The current version is fully functional as a local-only clipboard manager.

---

## [1.1] - 2026-01-18

### Added
- **First-launch onboarding** — Welcome tutorial with permissions setup and keyboard shortcuts guide
- **App source attribution** — See which app each clip came from with app icon
- **Excluded apps list** — Block sensitive apps (1Password, banking apps) from clipboard capture
- **Duplicate detection** — Automatically consolidate identical clips
- **Keyboard navigation** — Arrow keys and vim-style j/k navigation in history
- **Paste count badges** — Track how many times each item was pasted
- **Menu bar icon options** — Choose between List and Minimal icon styles
- **Sound effects toggle** — Optional paste confirmation sounds (opt-in)
- **URL tracking stripping** — Automatically removes utm_*, fbclid, gclid from copied URLs
- **Pinned items persistence** — Pinned items survive app restart
- **Hover highlighting** — Visual feedback with glass material effect on hover
- **Content-type icons** — Link, code, or text icons for faster visual scanning

### Changed
- **Security-by-default** — Authentication now required to reduce any security setting
- **Smarter time display** — Compact format (41s → 15m → 2h → 3d)
- **Compact stats** — Shows "21w · 350c" instead of verbose text
- **Aligned metadata** — Fixed-width columns for cleaner visual scanning
- **Renamed setting** — "Protect passwords" → "Detect & skip passwords" for clarity

### Fixed
- **Metadata no longer wraps** — Single-line metadata regardless of content length

---

## [1.0.1] - 2026-01-18

### Fixed
- **Touch ID unlock loop** — Using Touch ID no longer closes the clipboard history. Added 30-second grace period so you stay authenticated between accesses.
- **Smoother popover after auth** — Added slight delay for Touch ID dialog to fully dismiss before showing clipboard.

### Changed
- **Broader compatibility** — Now supports macOS 14 Sonoma and later (was Sequoia-only). All Apple Silicon Macs supported (M1+).
- **Updated website** — New saneclip.com with improved Open Graph previews.

---

## [1.0.0] - 2026-01-17

### Added
- **Clipboard history** — Automatically captures everything you copy
- **Touch ID protection** — Optional biometric lock for clipboard access
- **Keyboard shortcuts** — ⌘⇧V for history, ⌘⌃1-9 for quick paste
- **Paste as plain text** — ⌘⇧⌥V strips formatting
- **Pin favorites** — Keep important clips always accessible
- **Search** — Filter history by content
- **Password protection** — Auto-removes quick-cleared items (password managers)
- **Settings** — Configurable history size, Touch ID, keyboard shortcuts
- **Auto-updates** — Sparkle integration for seamless updates
- **Launch at login** — Optional startup on login

### Technical
- Native SwiftUI app for macOS
- Hardened runtime with notarization
- 100% Transparent Code on GitHub

---

## [Unreleased]

### Planned for v1.5
- Multiple paste modes (plain text, UPPERCASE, lowercase, Title Case)
- Smart snippets with placeholders
- Rich search filters
- See [GitHub Issues](https://github.com/sane-apps/SaneClip/issues) for full plans
