# Security Policy

> [README](README.md) · [ARCHITECTURE](ARCHITECTURE.md) · [DEVELOPMENT](DEVELOPMENT.md) · [PRIVACY](PRIVACY.md) · [SECURITY](SECURITY.md)

## Supported Versions

For the latest security fixes, use the current [Mac download](https://saneclip.com/download). See the [changelog](CHANGELOG.md) for past fixes.

## Security Features

SaneClip includes several security features:

### Touch ID Protection
- Optional biometric authentication to access clipboard history
- 30-second grace period after authentication
- Use your Mac password if Touch ID is unavailable

### Password Manager Protection
- SaneClip skips copies marked as concealed or automatically generated.
- By default it also skips known password managers and text that looks like a password. Detection can miss passwords, card numbers and API keys.
- In Settings → Privacy, you can exclude apps or change password detection.

### Storage and Network Access
- History and snippets are separate files in the app’s Application Support folder. History encryption covers saved history and pictures. It does not cover snippets or exported JSON files.
- History stays on your Mac by default. You can turn on iCloud sync in Settings. With History Encryption on, your other devices can’t open clips synced from this Mac yet.
- The direct Mac app checks for updates and validates licenses. The Setapp edition reports use to Setapp.

### Hardened Runtime
- App is signed with hardened runtime
- Notarized by Apple

## Reporting a Vulnerability

If you discover a security vulnerability, please:

1. **Do NOT** open a public GitHub issue
2. Email security concerns to: [hi@saneapps.com](mailto:hi@saneapps.com)
3. Include:
   - Description of the vulnerability
   - Steps to reproduce
   - Potential impact
   - Suggested fix (if any)

### Response Timeline

- **Acknowledgment**: Within 48 hours
- **Initial assessment**: Within 1 week
- **Fix timeline**: Depends on severity, typically 1-4 weeks

### Disclosure Policy

- We will coordinate with you on disclosure timing
- Credit will be given unless you prefer anonymity
- We aim to fix critical issues before public disclosure

## Security Best Practices for Users

1. **Enable Touch ID** if you handle sensitive data
2. **Review excluded apps** to ensure password managers are blocked
3. **Check pinned clips before screen sharing.** Clear History leaves them in place.
4. **Keep updated** — enable automatic updates in Settings

## Threat Model

SaneClip is designed for individual users on personal Macs. It is NOT designed for:

- Enterprise/multi-user environments (no access controls)
- Highly sensitive data (consider dedicated password managers)
- Air-gapped or compliance-regulated systems

## Dependencies

SaneClip uses these third-party dependencies:

| Package | Purpose | Security Review |
|---------|---------|-----------------|
| [Sparkle](https://sparkle-project.org/) | Auto-updates | Widely used, EdDSA signed |
| [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) | Global hotkeys | Well-maintained |

All dependencies are pinned to specific versions.
