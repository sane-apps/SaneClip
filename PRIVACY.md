# Privacy Policy

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

**Effective Date:** December 26, 2026
**Last Updated:** December 26, 2026

SaneClip is built so your clipboard stays yours. This page explains what stays local, when the app uses the network, and why.

## The Short Version

- Your clipboard history stays on your Mac by default
- Clipboard contents are never sent to SaneApps servers
- Optional iCloud sync uses your own iCloud account between your own devices, not a SaneApps sync server
- With History Encryption on, your other devices can’t open clips synced from this Mac yet.
- Explicit export/share actions move clipboard data only when you initiate them
- The direct Mac app stopped sending usage counts to SaneApps in 2.3.30. Earlier versions sent anonymous counts such as launches and update status.
- The Setapp edition tells Setapp that the app is being used. Setapp links this to your account and device and may receive the app and macOS versions. It never receives your clips.
- You can try the direct Mac app without an account

## What Stays Local

SaneClip stores the following locally on your device:

- Clipboard history
- App settings
- Touch ID and security preferences
- Excluded apps and rules
- Snippets, stored separately from encrypted history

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
- **Stripe (Stripe Managed Payments)** is the Merchant of Record for direct purchases and handles payment and tax. Checkout does not receive your clipboard history.
- **SaneApps license server (`license.saneapps.com`)** to issue and validate direct license keys
- **Cloudflare Web Analytics** on public website pages for cookie-free aggregate traffic stats, such as page views and referrers

Checkout and website analytics are separate from the app’s update and license checks.

## iCloud Sync And Encryption

SaneClip does not run a clipboard sync server. If you enable sync, SaneClip uses Apple's CloudKit in your own iCloud account to move clipboard items between your devices.

With History Encryption on, your other devices can’t open clips synced from this Mac yet. SaneClip encrypts clip contents before uploading them to iCloud. Clips uploaded before you turned on History Encryption stay unencrypted by SaneClip unless you edit them. The key stays on this Mac. Details such as the time, source app and device name are separate from the encrypted content.

Without History Encryption, iCloud still protects data in transit and at rest. SaneClip adds no further encryption to those uploads.

## Password Protection

SaneClip includes optional protection for sensitive clipboard data:

- Touch ID or password lock for history access
- Password detection, which skips text that looks like a password. It can miss passwords, card numbers and API keys.
- Optional rules can remove tracking parameters from URLs. Auto-delete is off by default and skips pinned clips.

## Your Control

You can:

- Clear your history at any time
- Turn off optional sync
- Export your history as unencrypted JSON. Keep this file private, even if you encrypt history on your Mac.
- Delete local app data

## Contact

Questions about privacy?

- GitHub: [github.com/sane-apps/SaneClip](https://github.com/sane-apps/SaneClip)
- Email: [hi@saneapps.com](mailto:hi@saneapps.com)
