#if os(macOS) && !APP_STORE && !SETAPP
import AppKit
import Darwin
import SaneUI

enum SaneAppMover {
    // An existing copy may be a Store installation, a different app with
    // the same name, or a link. Only Finder should offer to replace it.
    static func destinationsAreFree(
        _ candidates: [SaneApplicationMover.DestinationCandidate],
        fileManager: FileManager = .default
    ) -> Bool {
        !candidates.isEmpty && candidates.allSatisfy { candidate in
            do {
                _ = try fileManager.attributesOfItem(atPath: candidate.url.path)
                return false
            } catch let error as CocoaError {
                return error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
            } catch {
                return false
            }
        }
    }

    enum FinderTarget: Equatable {
        case reveal(URL)
        case downloads
    }

    static func finderTarget(for bundle: URL) -> FinderTarget {
        bundle.pathComponents.contains("AppTranslocation") ? .downloads : .reveal(bundle)
    }

    static func openDownloads(open: (URL) -> Bool) {
        // The sandbox's NSHomeDirectory points inside the app container.
        if let path = getpwuid(getuid())?.pointee.pw_dir {
            let home = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            if open(home.appendingPathComponent("Downloads", isDirectory: true)) { return }
        }
        _ = open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    // The sandbox cannot install to /Applications. Finder handles conflicts and permissions.
    @MainActor
    static func showInstallGuidanceIfNeeded(isolated: Bool) {
        let app = Bundle.main.bundleURL
        let preview = isolated && ProcessInfo.processInfo.arguments.contains("--preview-install-guidance")
        guard preview || (!isolated && !SaneApplicationMover.shouldSkipMove() &&
            !SaneInstallLocation.isInApplicationsDirectory(app.path)) else { return }

        let target = finderTarget(for: app)
        let candidates = SaneApplicationMover.destinationCandidates(appBundleName: app.lastPathComponent)
        showGuidance(
            destinationFree: preview || destinationsAreFree(candidates),
            translocated: target == .downloads,
            present: { $0.runModal() },
            reveal: {
                switch target {
                case let .reveal(url): NSWorkspace.shared.activateFileViewerSelecting([url])
                case .downloads: openDownloads { NSWorkspace.shared.open($0) }
                }
            }
        )
    }

    @MainActor
    static func showGuidance(
        destinationFree: Bool,
        translocated: Bool = false,
        present: (NSAlert) -> NSApplication.ModalResponse,
        reveal: () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Move SaneClip to Applications"
        if translocated {
            alert.informativeText = "Drag SaneClip from your Downloads folder, or wherever you saved it, into Applications. Quit SaneClip, then open it from Applications to get updates."
        } else {
            alert.informativeText = destinationFree
                ? "In Finder, drag SaneClip into Applications. Quit SaneClip, then open it from Applications to get updates."
                : "Check Applications in Finder first. If SaneClip is already there, quit SaneClip, open that copy and choose Check for Updates. Otherwise, drag SaneClip into Applications, quit SaneClip, then open it from Applications."
        }
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        if present(alert) == .alertFirstButtonReturn { reveal() }
    }
}

enum SaneClipDirectSupport {
    @MainActor
    static func install() {
        SaneDirectSupportCopy.current = SaneDirectSupportCopy(
            buttonTitle: "Donate",
            buttonHelp: "Donate on GitHub Sponsors",
            accessibilityLabel: "Donate",
            destinationURL: URL(string: "https://github.com/sponsors/MrSaneApps")!,
            aboutRowTitle: "Donate",
            freeAppTitle: "This app is free now",
            freeAppDetail: "Every feature stays unlocked. Donate only if you want to support it.",
            welcomeIncludedDetail: "Every feature is included. Setup stays the same. Donate only if you want to support it.",
            expiredOpenSourceDetail: "SaneApps open-sourced this app. Every feature stays unlocked. Donate only if you want to support it.",
            expiredCardTitle: "Donate",
            expiredCardSubtitle: "Optional. The app stays free."
        )
    }
}

#endif
