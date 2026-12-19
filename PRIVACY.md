# Privacy Policy

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

**Effective Date:** March 26, 2026
**Last Updated:** December 19, 2026

SaneClip is built so your clipboard stays yours. This page explains what stays local, when the app uses the network, and why.

## The Short Version

- Your clipboard history stays on your Mac by default
- Clipboard contents are never sent to SaneApps servers
- Optional iCloud sync uses your own iCloud account between your own devices, not a SaneApps sync server
- When History Encryption is enabled, synced clipboard content is encrypted before upload. Encrypted clips cannot be opened on your other devices yet.
- Explicit export/share actions move clipboard data only when you initiate them
- The direct download and App Store editions send no usage counts or analytics. The Setapp edition tells Setapp that the app is being used. Setapp links this to your Setapp account and device, and may also receive technical details such as the app and macOS version. It never receives your clips. Earlier versions sent a few anonymous counts, such as Basic or Pro launches and update status; current versions send none
- No account is required

## What Stays Local

SaneClip stores the following locally on your device:

- Clipboard history
- App settings
- Touch ID and security preferences
- Excluded apps and rules

Your clipboard contents are not uploaded to SaneApps servers.

## When SaneClip Uses The Network

SaneClip uses the network only when:

- You enable iCloud sync between your own Apple devices
- It checks for app updates
- It validates a direct-download license key with SaneApps’ license server (`license.saneapps.com`)
- In the Setapp edition, it tells Setapp that the app is being used

## What SaneClip Does Not Collect

- Your clipboard contents on SaneApps servers
- Personal files from your Mac
- Screenshots
- Keystrokes outside the clipboard items you choose to keep
- Usage counts (except the Setapp edition, as explained above)
- Names, email addresses, advertising identifiers, or cross-site tracking identifiers
- Data for sale to advertisers or data brokers

## Third-Party Services

SaneClip uses:

- **Sparkle** for update checks on the direct-download version
- **CloudKit / iCloud** if you turn on sync between your devices
- **Stripe (Stripe Managed Payments)** as Merchant of Record to process direct purchases and tax
- **SaneApps license server (`license.saneapps.com`)** to issue and validate direct license keys
- **Cloudflare Web Analytics** on public website pages for cookie-free aggregate traffic stats, such as page views and referrers

These website services apply to `saneclip.com` pages, not to your clipboard history inside the app.

## iCloud Sync And Encryption

SaneClip does not run a clipboard sync server. If you enable sync, SaneClip uses Apple's CloudKit in your own iCloud account to move clipboard items between your devices.

When History Encryption is enabled, clipboard content is encrypted with AES-GCM before it is uploaded to CloudKit. The key stays on the device that made it, so encrypted clips cannot be opened on your other devices yet. In that mode, SaneApps cannot read your synced clipboard content, and Apple receives encrypted payloads rather than plaintext clipboard content.

Without History Encryption, iCloud still uses Apple's transport and at-rest protections, but SaneClip does not represent that as app-level end-to-end encryption. The stronger "not readable by SaneApps or Apple" claim applies to History Encryption.

## Password Protection

SaneClip includes optional protection for sensitive clipboard data:

- Touch ID or password lock for history access
- Password detection, which skips text that looks like a password. It can miss some, and it does not skip card numbers or API keys.
- Cleanup rules for copied content you do not want to keep

## Your Control

You can:

- Clear your history at any time
- Turn off optional sync
- Delete exported files you created outside SaneClip
- Delete local app data

## Contact

Questions about privacy?

- GitHub: [github.com/sane-apps/SaneClip](https://github.com/sane-apps/SaneClip)
- Email: [hi@saneapps.com](mailto:hi@saneapps.com)
