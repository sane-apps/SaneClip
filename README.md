<div align="center">

# 🔐 SaneClip

### A Clipboard Manager That Takes Privacy Seriously

**Search your clipboard history and bring back a copy you lost.**

**Free download, Pro unlock.** Get SaneClip free from the Mac App Store with Basic features. Unlock Pro once for unlimited history, OCR, encryption, and more.

[![Download on the Mac App Store](https://img.shields.io/badge/Download_on_the-Mac_App_Store-black?style=flat-square&logo=apple&logoColor=white)](https://apps.apple.com/app/id6758898132)
[![GitHub stars](https://img.shields.io/github/stars/sane-apps/SaneClip?style=flat-square)](https://github.com/sane-apps/SaneClip/stargazers)
[![License: PolyForm Shield](https://img.shields.io/badge/License-PolyForm%20Shield-blue.svg?style=flat-square)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-14.0+-blue?style=flat-square)](https://www.apple.com/macos/)
[![iOS](https://img.shields.io/badge/iOS-18.0+-blue?style=flat-square)](https://www.apple.com/ios/)
[![Pricing](https://img.shields.io/badge/App_Store-Free_%2B_Pro_unlock-green?style=flat-square)](https://saneclip.com)
[![Listed on macOS apps list](https://img.shields.io/badge/Listed%20on-macOS--apps--list%20(40k%E2%98%85)-black?style=flat-square)](https://github.com/serhii-londar/open-source-mac-os-apps)

> **⭐ Star this repo if you find it useful!** · **[⬇️ Start a free 14-day Pro trial](https://saneclip.com/download)** · **[💰 Buy Pro for $14.99 once](https://go.saneapps.com/buy/saneclip?ref=github-readme)** · **[📦 Get the $34.99 SaneApps Everything Bundle](https://go.saneapps.com/buy/bundle?ref=saneclip-github-readme)**

<img src="docs/images/screenshot-popover.png" alt="SaneClip Screenshot" width="600">

<p>
  <a href="#whats-new">What's New</a> •
  <a href="#features">Features</a> •
  <a href="#security">Security</a> •
  <a href="#automation">Automation</a> •
</p>

</div>

---

## 🚨 The Problem

Most clipboard managers are **security nightmares**:
- ❌ Store your passwords, API keys, and credit cards in **plaintext**
- ❌ Send your clipboard data to the **cloud**
- ❌ Track everything you copy with **analytics**
- ❌ Let **any app** access your clipboard history without permission

**You deserve better.**

---

## ✅ The Solution

SaneClip is the **first clipboard manager** built with security as the foundation:

| Security Feature | What It Does |
|------------------|--------------|
| **🔒 AES-256-GCM Encryption (Pro)** | Encrypts saved history on this Mac. Separate snippets and exported JSON files are outside that protection. |
| **🔐 Touch ID History Lock (Pro)** | Locks history behind biometrics. 30-second grace period means no repeated prompts. |
| **🛡️ Keychain Integration** | Local protection keys are stored in macOS Keychain — never in plain JSON files. |
| **🚫 Automation Confirmation** | Destructive URL-scheme commands require user approval. No silent data loss. |
| **⚠️ URL Scheme Confirmation** | Destructive commands (copy, paste, clear) require user approval. No silent data loss. |
| **📵 App Exclusions** | Block 1Password, banking apps, or any sensitive app from clipboard capture entirely. |
| **🕵️ Password Detection** | Skips text that looks like a password. |

**On-device by default. Clipboard contents never go to SaneApps servers. Optional iCloud sync uses your own account. With History Encryption on, your other devices can’t open clips synced from this Mac yet.**

---

<a id="whats-new"></a>

## 🆕 Current macOS Direct Download: v2.3.30

**Current direct-download release (December 2026)**

- Recover a sample clip, reuse a saved reply and read text from an image without replacing your clipboard
- See how to exclude sensitive apps from history
- Retry checkout after an interruption or restore an existing purchase

- ✅ License checks are more reliable: a problem on the license server can no longer lock an app you paid for
- ✅ Keeps image history lighter in memory with on-disk thumbnails and full originals only when needed
- ✅ Cleans up leftover Sparkle updater helpers after automatic update checks
- ✅ Starts direct downloads with a free 14-day Pro trial, then requires Pro for continued use
- ✅ Accepts a valid direct SaneApps Everything Bundle license as a SaneClip Pro unlock
- ✅ Adds optional private Rewrite, Summarize, and Extract Key Points previews on macOS 26+ Macs that support Apple Intelligence; generated text is copied only when you choose Copy
- ✅ Keeps only one SaneClip copy running so duplicate launches do not fight over clipboard history
- ✅ Pastes from the floating history window back into your app without focus stealing or first-click misses
- ✅ Keeps the Pro floating history window steady in keep-open mode instead of flickering closed and open
- ✅ Improves Pro Paste Stack recording, pinning, and toolbar behavior
- ✅ Adds bulk delete for selected merge-queue clips
- ✅ Keeps Edit Text Save and Cancel buttons visible while editing long clips
- ✅ Makes Clipboard Rules switches update visibly as soon as they are clicked
- ✅ Adds a trailing-newline cleanup rule and broader tracking-parameter cleanup
- ✅ Scrolls large mixed-app histories more smoothly with cached source-app icons
- ✅ Keeps pinned clips from being trimmed when history fills up
- ✅ Clears widget and iOS preview caches when encrypted history or Touch ID lock is enabled
- ✅ Adds eight UI localizations: French, German, Spanish, Italian, Portuguese (Brazil), Japanese, Simplified Chinese, and Korean

---

## 🧾 Full Pro for 14 Days + Pay Once

The direct download starts with 14 days of Pro access. Pro costs $14.99 once. A valid direct [SaneApps Everything Bundle](https://go.saneapps.com/buy/bundle?ref=saneclip-readme-pricing) license also unlocks SaneClip Pro. The iPhone/iPad companion remains a separate free App Store download that uses your iCloud account for sync.

If the trial ends while SaneClip is open, it keeps saving clips until you quit. When you reopen SaneClip, you need Pro to save new clips. At 50 clips or more, each new distinct clip can replace the oldest unprotected clip. SaneClip keeps pinned clips, clips in the Paste Stack and clips waiting to upload. If all older clips are protected, it keeps the new copy too. App Store Basic uses the same history rule.

### Pro includes
- Unlimited history
- Touch ID history lock
- History encryption (AES-256-GCM)
- OCR Capture for text grabs and searchable screenshot sidecars
- Smart paste + plain text paste
- Text transforms
- Paste stack (FIFO/LIFO)
- Resizable floating history window with remembered position
- Drag clips out to other apps
- Snippets with placeholders
- Titles, tags, collections, and item notes
- Clipboard rules
- Export and import
- Pinning, search, source-aware filtering, screenshots, excluded apps, and auto-delete controls
- Capture Screenshot into history
- Free iPhone/iPad companion app with optional private iCloud sync

---

<a id="features"></a>

## ⚡️ Features

### Keyboard-First Design

- **⌘⇧⌃Y** — Open clipboard history
- **⌘⌃1-9** — Paste items 1-9 instantly
- **⌘⇧⌥V** — Paste as plain text
- **⌘⌃V** — Paste from stack (oldest or newest first — configurable in Settings)
- **↑↓ or j/k** — Navigate through history

### Smart Snippets

Create reusable text templates with dynamic placeholders:

```
Hello {{name}},

Thank you for your {{reason}}.
Today's date is {{date}}.

Best regards,
{{clipboard}}
```

**Built-in placeholders:**
- `{{name}}` — Prompts for input when pasting
- `{{date}}` — Auto-fills current date
- `{{time}}` — Auto-fills current time
- `{{clipboard}}` — Current clipboard content

### Text Transforms

Right-click any text item and choose "Paste As..." to transform before pasting:

| Transform | Description |
|-----------|-------------|
| UPPERCASE | Convert to all caps |
| lowercase | Convert to all lowercase |
| Title Case | Capitalize each word |
| Trimmed | Remove leading/trailing whitespace |
| Reverse Lines | Reverse order of lines |
| JSON Pretty Print | Format JSON with indentation |
| Strip HTML | Remove HTML tags, keep text |
| Markdown to Plain | Strip markdown formatting |

### Clipboard Rules

In Settings → Clipboard, choose which rules to apply when you copy. URL cleanup is off by default.

- **Strip URL Tracking** — Removes utm_*, fbclid, gclid, etc.
- **Auto-Trim Whitespace** — Remove leading/trailing whitespace
- **Lowercase URLs** — Convert URLs to lowercase
- **Normalize Line Endings** — Convert to consistent line breaks
- **Remove Duplicate Spaces** — Collapse multiple spaces

### Organization

- **📌 Pin Favorites** — Keep frequently-used text always accessible
- **🔍 Instant Search** — Filter by content, source app, or date
- **🎨 Source-Aware Colors** — Every clip is color-coded by source app (Messages green, Safari blue, Mail red, and more)
- **📱 App Source Attribution** — See which app each clip came from
- **🔄 Duplicate Detection** — Identical clips automatically consolidate
- **📊 Paste Count Badges** — Track how many times you've used each item
- **⏱️ Auto-Expire** — Off by default. Choose 1 hour, 24 hours, 7 days or 30 days for unpinned clips.
- **🖼️ Image Capture** — Copies images too, not just text

### macOS Widgets

Add SaneClip widgets to your desktop or Notification Center:

| Widget | Sizes | Description |
|--------|-------|-------------|
| **Recent Clips** | Small, Medium | Shows your 3-5 most recent clipboard items |
| **Pinned Clips** | Small, Medium | Quick access to your pinned favorites |

### Data Management

Open **Settings → History** for limits, backups and storage usage. Password protection, encryption and excluded apps are in **Settings → Privacy**.

- **📤 Export History** — Save clips, available pictures and pins as unencrypted JSON. Keep the file private.
- **📥 Import History** — Merge skips matching IDs. Replace All asks whether to keep your pins. Backups made before 2.3.30 lack picture data and pin order.
- **⚙️ Settings Backup** — Export your settings and import them on another Mac
- **📊 Storage Stats** — View detailed statistics about your clipboard

---

<a id="automation"></a>

## 🤖 Automation

### URL Scheme

Control SaneClip programmatically via `saneclip://` URLs:

| URL | Action |
|-----|--------|
| `saneclip://paste?index=0` | Paste item at index |
| `saneclip://search?q=keyword` | Open search with query |
| `saneclip://snippet?name=MySnippet` | Paste snippet by name |
| `saneclip://copy?text=Hello` | Copy text to clipboard |
| `saneclip://history` | Show history window |
| `saneclip://export` | Export history to a file you choose |
| `saneclip://clear` | Clear history (with confirmation) |

### Siri Shortcuts

SaneClip integrates with Shortcuts.app via App Intents:

- **Get Clipboard History** — Returns recent text items
- **Paste Clipboard Item** — Pastes item at specified index
- **Search Clipboard** — Search history and return matches
- **Copy to SaneClip** — Copy text to clipboard
- **Clear Clipboard History** — Clear all non-pinned items
- **Paste Snippet** — Copies a snippet by name to the clipboard. Use SaneClip for snippets that ask you to fill in fields.
- **List Snippets** — Returns all snippet names

### Automation Status

SaneClip currently exposes URL schemes, App Intents, and Shortcuts actions. Webhook delivery code is not exposed in the current settings UI, so it is not advertised as an end-user automation path for this release.

---

<a id="security"></a>

## 🔒 Security

SaneClip is **privacy-first**:

- ✅ **On-Device by Default** — Your clipboard history stays on your Mac unless you enable sync or explicitly export/share it
- ✅ **Optional iCloud Sync** — Syncs through your own iCloud account, not a SaneApps server
- ✅ **Protected Shared Caches** — When History Encryption or Touch ID lock is enabled, widget and iOS preview caches are cleared instead of keeping plaintext clip mirrors
- ✅ **No Clipboard-Content Upload to SaneApps** — Clipboard contents are not sent to SaneApps servers
- ✅ **100% Transparent Code** — Verify yourself at [github.com/sane-apps/SaneClip](https://github.com/sane-apps/SaneClip)
- ✅ **PolyForm Shield License** — Community-auditable, source-available

**Password Detection:** Skips text that looks like a password.

See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md) for full details.

---

## 📦 Installation

**The direct download starts with a free 14-day Pro trial.** Once the trial ends, you need Pro to capture clips on your next launch. Pro costs $14.99 once. The iPhone/iPad companion remains a separate free App Store download that uses your iCloud account for sync.

**[Buy Pro ($14.99 once)](https://go.saneapps.com/buy/saneclip?ref=github-readme)** for OCR capture, unlimited history, Touch ID lock, encryption-at-rest, smarter paste, snippets, and advanced rules.

Need more than one direct Mac Pro app? **[Get the SaneApps Everything Bundle ($34.99 once)](https://go.saneapps.com/buy/bundle?ref=saneclip-readme-install)** and activate SaneClip with the same valid direct bundle license.

### Install

```bash
# Homebrew (optional)
brew install --cask sane-apps/tap/saneclip

# Already use Homebrew and want it to manage an existing install:
brew install --cask --adopt sane-apps/tap/saneclip
```

Or **[download directly](https://saneclip.com)** · or [build from source](#-development)

The direct download is the canonical Mac release channel and updates itself automatically via Sparkle. `brew upgrade` works too if you choose the Homebrew cask.

### Requirements

**macOS App:**
- macOS 14.0 (Sonoma) or later
- Apple Silicon Mac (M1+)

**iOS Companion App:**
- iOS 18.0 or later
- iPhone or iPad

---

## 🛠️ Development

> **Cloning without starring?** For real? **[⭐ Star it first](https://github.com/sane-apps/SaneClip)**. Help others discover quality software.

```bash
# Clone the repo
git clone https://github.com/sane-apps/SaneClip.git
cd SaneClip

# Build + test (preferred)
./scripts/SaneMaster.rb verify

# Launch
./scripts/SaneMaster.rb test_mode
```

SaneMaster runs XcodeGen when needed; only run `xcodegen generate` manually if you add files and want to refresh immediately.

See [DEVELOPMENT.md](DEVELOPMENT.md) for detailed setup and [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards.

### 🤝 Contributing

Before opening a PR:
1. **[⭐ Star the repo](https://github.com/sane-apps/SaneClip)** (if you haven't already)
2. Read [CONTRIBUTING.md](CONTRIBUTING.md)
3. Open an issue first to discuss major changes

**Building from source?** Consider [buying the app](https://saneclip.com) to support continued development.

---

## 📚 Documentation

| Document | Purpose |
|----------|---------|
| [README.md](README.md) | Product overview and doc map |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System design and major data flows |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to contribute |
| [DEVELOPMENT.md](DEVELOPMENT.md) | Development setup and guidelines |
| [SECURITY.md](SECURITY.md) | Security policy |
| [PRIVACY.md](PRIVACY.md) | Privacy practices |
| [`docs/`](docs/) | Public website and guide pages |

---

## 💬 Support

- 🐛 [Report a Bug](https://github.com/sane-apps/SaneClip/issues/new?template=bug_report.md)
- 💡 [Request a Feature](https://github.com/sane-apps/SaneClip/issues/new?template=feature_request.md)
- ❤️ [Sponsor on GitHub](https://github.com/sponsors/MrSaneApps)

### Crypto Donations

| Currency | Address |
|----------|---------|
| BTC | `3Go9nJu3dj2qaa4EAYXrTsTf5AnhcrPQke` |
| SOL | `FBvU83GUmwEYk3HMwZh3GBorGvrVVWSPb8VLCKeLiWZZ` |
| ZEC | `t1PaQ7LSoRDVvXLaQTWmy5tKUAiKxuE9hBN` |

---

## 🌟 Why Choose SaneClip?

| Other Clipboard Managers | SaneClip |
|--------------------------|----------|
| ❌ Plaintext storage | ✅ AES-256-GCM encryption |
| ❌ Third-party cloud sync | ✅ Optional iCloud sync through your own account, not a SaneApps sync server |
| ❌ Personal-content upload | ✅ Your clipboard contents stay on your Mac |
| ❌ Closed source | ✅ 100% Transparent Code (PolyForm Shield) |
| ❌ Subscription pricing | ✅ $14.99 one-time, free updates |
| ❌ No Touch ID protection | ✅ Biometric locks with grace period |
| ❌ No password detection | ✅ Skips text that looks like a password |

---

## 💡 Found a Bug? Want a Feature?

**[⭐ Star the repo first](https://github.com/sane-apps/SaneClip)** — Then open an issue. Stars help us prioritize which projects get the most attention.

- 🐛 [Report a Bug](https://github.com/sane-apps/SaneClip/issues/new?template=bug_report.md)
- 💡 [Request a Feature](https://github.com/sane-apps/SaneClip/issues/new?template=feature_request.md)

**If SaneClip helps you, star the repo.** Stars help other Mac users find maintained privacy-first software.

---

## 📦 Distribution Versions

SaneClip is available in two versions with different capabilities:

| Feature | Direct Download | Mac App Store |
|---------|:--------------------:|:-------------:|
| Clipboard History & Search | Unlimited with Pro | 50 items free, unlimited with Pro |
| AES-256-GCM Encryption | ✅ Pro | ✅ Pro |
| Touch ID Protection | ✅ Pro | ✅ Pro |
| Sensitive Data Detection | ✅ | ✅ |
| Snippets & Text Transforms | ✅ Pro | ✅ Pro |
| Keyboard Shortcuts | ✅ | ✅ |
| Siri Shortcuts & Widgets | ✅ | ✅ |
| **Auto-Paste into apps** | ✅ One-click paste | ❌ Copies to clipboard; press Cmd+V to paste |
| **Automatic Updates** | ✅ Built-in auto-updater | ✅ Via App Store |
| **iCloud Sync** | ✅ | ✅ |

> **Why the difference?** The direct download uses Accessibility for one-click paste. The Mac App Store version copies the item to your clipboard and shows a notification. Press Cmd+V to paste.

**Direct download:** [Start the free 14-day Pro trial at saneclip.com/download](https://saneclip.com/download) · [Buy Pro for $14.99 once](https://go.saneapps.com/buy/saneclip?ref=github-readme) · [Get the SaneApps Everything Bundle for $34.99 once](https://go.saneapps.com/buy/bundle?ref=saneclip-readme-direct) — includes Sparkle auto-updates.

---

## 📱 iOS Companion App (Free)

Your Mac clipboard history, on your iPhone and iPad. The iOS app is a free companion for viewing, searching, copying, pinning, sharing into SaneClip, and saving the current iPhone clipboard. The full automation and paste power tools live on Mac.

- **History Tab** — Browse recent clips with source-aware colors, tap-to-copy, and haptic feedback
- **Pinned Tab** — Quick access to your favorites
- **Detail View** — Full content preview with selectable text, tappable URLs, and image rendering
- **Siri Shortcuts** — "Get recent clips", "Search clips", "Copy last clip" via Shortcuts app
- **Share Extension** — Save text and URLs to SaneClip from any app's share sheet
- **iOS Widgets** — Recent and Pinned clips for Home Screen and Lock Screen
- **iCloud Sync** — Keep Mac and iPhone/iPad history in sync through your own iCloud account while the companion app is active

---

## 🏆 Compare SaneClip

Looking at alternatives? Here's how SaneClip stacks up:

| Feature | SaneClip | Paste | Maccy | Pastebot | CopyClip |
|---------|:--------:|:-----:|:-----:|:--------:|:--------:|
| **AES-256 Encryption** | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Touch ID Protection** | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Sensitive Data Detection** | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Password Manager Safety** | ✅ | ✅ | ✅ | — | — |
| **Clipboard Rules** | ✅ | ❌ | ❌ | ❌ | ❌ |
| **URL Schemes & Shortcuts** | ✅ | — | ❌ | ✅ (Shortcuts + CLI) | ❌ |
| **Siri Shortcuts & Widgets** | ✅ | — | ❌ | — | ❌ |
| App Exclusions | ✅ | ✅ | ✅ | ✅ | ❌ |
| Source App Colors | ✅ | ✅ | ❌ | ✅ | ❌ |
| Text Transforms | ✅ | ❌ | ❌ | ✅ | ❌ |
| Paste Stack | ✅ | ❌ | ❌ | ✅ | ❌ |
| Snippets & Placeholders | ✅ | ✅ | ❌ | ✅ | ❌ |
| iOS Companion App | ✅ Free | ✅ (in every plan) | ❌ | ❌ | ❌ |
| iCloud Sync | ✅ | ✅ | ❌ | ✅ | ❌ |
| 100% Transparent Code | ✅ | ❌ | ✅ | ❌ | ❌ |
| 100% Private | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Price** | **$14.99** | $29.99/yr or Lifetime | Free | $39 (incl. 1 yr updates) | Free |

<sub>Competitor facts checked on each company's own page, 17 Oct 2026. — = not stated publicly. Full comparison: https://saneclip.com/mac-clipboard-manager-alternatives.html</sub>

**Bottom line:** SaneClip combines strong privacy controls, automation, OCR capture, and a free companion app in a way the usual clipboard managers still do not.

---

## 📝 License

[PolyForm Shield 1.0.0](https://polyformproject.org/licenses/shield/1.0.0) — free for any use except building a competing product. See [LICENSE](LICENSE) for details.

---

<div align="center">

**Made with ❤️ in 🇺🇸 by [Mr. Sane](https://github.com/MrSaneApps)**

**Not fear, but power, love, sound mind** — 2 Timothy 1:7

</div>

## Third-Party Notices

Third-party open-source attributions are documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

<!-- SANEAPPS_AI_CONTRIB_START -->
### Become a Contributor (Even if You Don't Code)

Are you tired of waiting on the dev to get around to fixing your problem?  
Do you have a great idea that could help everyone in the community, but think you can't do anything about it because you're not a coder?

Good news: you actually can.

Copy and paste this into Claude or Codex, then describe your bug or idea:

```text
I want to contribute to this repo, but I'm not a coder.

Repository:
https://github.com/sane-apps/SaneClip

Bug or idea:
[Describe your bug or idea here in plain English]

Please do this for me:
1) Understand and reproduce the issue (or understand the feature request).
2) Make the smallest safe fix.
3) Open a pull request to https://github.com/sane-apps/SaneClip
4) Give me the pull request link.
5) Open a GitHub issue in https://github.com/sane-apps/SaneClip/issues/new?template=bug_report.md that includes:
   - the pull request link
   - a short summary of what changed and why
6) Also give me the exact issue link.

Important:
- Keep it focused on this one issue/idea.
- Do not make unrelated changes.
```

If needed, you can also just email the pull request link to hi@saneapps.com.

I review and test every pull request before merge.

If your PR is merged, I will publicly give you credit, and you'll have the satisfaction of knowing you helped ship a fix for everyone.
<!-- SANEAPPS_AI_CONTRIB_END -->
