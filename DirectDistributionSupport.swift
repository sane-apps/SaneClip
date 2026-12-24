#if os(macOS) && !APP_STORE && !SETAPP
import AppKit
import SaneUI

enum SaneAppMover {
    typealias Prompt = SaneApplicationMover.Prompt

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

    @MainActor
    @discardableResult
    static func moveToApplicationsFolderIfNeeded(prompt: Prompt) -> Bool {
        guard !SaneApplicationMover.shouldSkipMove(),
              !SaneInstallLocation.isInApplicationsDirectory(Bundle.main.bundlePath) else { return false }
        let candidates = SaneApplicationMover.destinationCandidates(appBundleName: Bundle.main.bundleURL.lastPathComponent)
        guard destinationsAreFree(candidates) else {
            let alert = NSAlert()
            alert.messageText = "Check your Applications folder"
            alert.informativeText = "SaneClip couldn’t find a free installation location. To update an existing copy, use Check for Updates in that app or choose Replace in Finder."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return false
        }
        return SaneApplicationMover.moveToApplicationsFolderIfNeeded(prompt: prompt)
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
