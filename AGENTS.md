# SaneClip Agent Instructions

Follow `~/AGENTS.md` first (cross-LLM policy source of truth). This file carries SaneClip-specific facts.

Philosophy: `~/SaneApps/meta/Brand/NORTH_STAR.md`

## What Is This

Clipboard manager for macOS with Touch ID security. Website: saneclip.com (`docs/`, Cloudflare Pages).

## Source Of Truth

- Full SOP, rules, protocols: `DEVELOPMENT.md`
- Code standards, commit format: `CONTRIBUTING.md`
- Architecture: `ARCHITECTURE.md`
- Current session context: `~/SaneApps/SESSION_HANDOFF.md` on the Mini
- Project config: `project.yml` (XcodeGen)

Product roster (canonical): macOS = SaneHosts, SaneClip, SaneClick, SaneSales, SaneVideo; Safari on Mac, iPhone and iPad = SaneBar (Safari extension that hides Shorts, Reels and endless feeds; $4.99 one-time universal App Store purchase; https://sanebar.com); iOS = SaneScan (iPhone/iPad only), SaneLot; SaaS = SaneCite.

## Bundle IDs (two apps share a name; mixing them points tests at the user's real data)

| Config | Bundle ID | Use |
|--------|-----------|-----|
| **Debug** | `com.saneclip.dev` | Local testing only |
| **Release** | `com.saneclip.app` | Production/users |

Do not run `tccutil reset` against the `.app` bundle ID: it wipes the permissions real users granted, and they must re-grant them by hand.

## Key Files

| Need | Check |
|------|-------|
| Clipboard logic | `Core/ClipboardManager.swift` |
| Settings model | `Core/SettingsModel.swift` |
| Data models | `Core/Models/` |
| UI components | `UI/` directory |

## Build, Test, Release (Mini-first)

- Canonical route: run `./scripts/SaneMaster.rb verify` on the Mac Mini (build + tests).
- Local Xcode builds on the Air are an explicitly-approved fallback only.
- Release: run `./scripts/SaneMaster.rb release_preflight`, then `./scripts/SaneMaster.rb appstore_preflight` for App Store lanes, then `bash ~/SaneApps/infra/SaneProcess/scripts/release.sh --project <path> --full --version X.Y.Z --notes "..." --deploy`. The release script publishes the signed ZIP, appcast, website, and Homebrew update through the guarded pipeline.
- Homebrew/distribution policy lives in the SaneProcess docs (`~/SaneApps/infra/SaneProcess/DEVELOPMENT.md`); the tap at `~/SaneApps/homebrew-tap` is a live release channel updated by release.sh.

## App Icon Rule

App icons are full square canvases — no squircle, no baked-in drop shadow; macOS applies its own squircle mask. Use `CGImageAlphaInfo.noneSkipLast` for opaque output. See `scripts/generate_icon.swift`.

## Research & Memory

- Past bugs/learnings: agentmemory `memory_recall` / `memory_smart_search` + Claude file memory. Serena is code-navigation only; its old memories are absorbed into agentmemory.
- Apple frameworks: `apple-docs` MCP. Library docs: `plugin:context7:context7`. GitHub search: `gh` CLI.
