import AppKit
import SaneUI

/// Questions and warnings that protect the customer's saved clips.
extension SaneClipAppDelegate {
    func observeDataSafetyRequests() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleSearchQueryRequest(_:)), name: .openSearchWithQuery, object: nil)
        center.addObserver(self, selector: #selector(handleExportRequest), name: .triggerExport, object: nil)
        center.addObserver(self, selector: #selector(warnAboutPlainPictures(_:)), name: .storedPicturesNotEncrypted, object: nil)
        guard !isIsolatedAIQAMode else { return }
        // A Keychain that is locked at login often opens within seconds. Try again before asking.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.warnAboutUnreadableFiles()
        }
    }

    // MARK: - saneclip://search and saneclip://export

    @objc private func handleSearchQueryRequest(_ notification: Notification) {
        let query = notification.object as? String ?? ""
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.presentExpiredTrialGateIfNeeded() else { return }
            self.withHistoryAuth { [weak self] in
                guard let self else { return }
                if !self.isHistoryPopoverVisible {
                    self.showHistoryPopover()
                }
                // The history view must be on screen before it can take the text.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    NotificationCenter.default.post(name: .historySearchQueryRequested, object: query)
                }
            }
        }
    }

    @objc private func handleExportRequest() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.presentExpiredTrialGateIfNeeded() else { return }
            self.withHistoryAuth {
                SettingsWindowController.schedulePendingAction(.historyExport)
                SettingsWindowController.open(tab: .history)
                NotificationCenter.default.post(name: .settingsHistoryExportRequested, object: nil)
            }
        }
    }

    /// `isShown` alone can stay true after another SaneClip window took the panel's place,
    /// and then the next click on the menu bar icon appeared to do nothing.
    var isHistoryPopoverVisible: Bool {
        popover.isShown && popover.contentViewController?.view.window?.isVisible == true
    }

    // MARK: - Clear History

    /// Same gate as opening history, then one plain question. Clearing cannot be undone.
    func confirmAndClearHistory() {
        withHistoryAuth { [weak self] in
            guard let self else { return }
            let count = self.clipboardManager.clearableClipCount
            let alert = NSAlert()
            alert.messageText = "Clear History?"
            alert.informativeText = Self.clearHistoryWarning(count: count, isSyncing: self.isSyncOn)
            alert.alertStyle = .warning
            guard count > 0 else {
                alert.messageText = "Nothing to Clear"
                alert.alertStyle = .informational
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                return
            }
            let clear = alert.addButton(withTitle: "Clear History")
            clear.hasDestructiveAction = true
            clear.keyEquivalent = ""
            let cancel = alert.addButton(withTitle: "Cancel")
            cancel.keyEquivalent = "\u{1b}"
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            self.clipboardManager.clearHistory()
        }
    }

    private var isSyncOn: Bool {
        #if ENABLE_SYNC
            !isIsolatedAIQAMode && SyncCoordinator.shared.isSyncEnabled
        #else
            false
        #endif
    }

    nonisolated static func clearHistoryWarning(count: Int, isSyncing: Bool) -> String {
        guard count > 0 else { return "Every clip you have is pinned. Pinned clips stay." }
        let clips = count == 1 ? "1 clip" : "\(count) clips"
        let place = isSyncing ? " from this Mac and your synced devices" : ""
        return "This deletes \(clips)\(place). Pinned clips stay. You cannot undo this."
    }

    // MARK: - Files that could not be read

    func warnAboutUnreadableFiles() {
        if clipboardManager?.unreadableHistory != nil, clipboardManager.retryLoadingHistory() == false {
            askAboutUnreadableFile(
                clipboardManager.unreadableHistory,
                title: "SaneClip could not open your clip history",
                things: "clips",
                startNewTitle: "Start New History",
                retry: { [weak self] in self?.clipboardManager.retryLoadingHistory() ?? false },
                startNew: { [weak self] in _ = self?.clipboardManager.startNewHistory() }
            )
        }
        let snippets = SnippetManager.shared
        if snippets.unreadableSnippets != nil, snippets.retryLoadingSnippets() == false {
            askAboutUnreadableFile(
                snippets.unreadableSnippets,
                title: "SaneClip could not open your snippets",
                things: "snippets",
                startNewTitle: "Start New Snippets",
                retry: { snippets.retryLoadingSnippets() },
                startNew: { snippets.startNewSnippets() }
            )
        }
    }

    private func askAboutUnreadableFile(
        _ file: ClipboardManager.UnreadableFile?,
        title: String,
        things: String,
        startNewTitle: String,
        retry: () -> Bool,
        startNew: () -> Void
    ) {
        guard let file else { return }
        // Bounded: each pass needs a click, and only Try Again repeats.
        while true {
            let alert = Self.unreadableFileAlert(title: title, things: things, startNewTitle: startNewTitle, hasCopy: file.copy != nil)
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if retry() { return }
            case .alertThirdButtonReturn where file.copy != nil:
                startNew()
                return
            case .alertThirdButtonReturn, .alertSecondButtonReturn:
                if alert.buttons.count > 2, let copy = file.copy {
                    NSWorkspace.shared.activateFileViewerSelecting([copy])
                }
                return
            default:
                return
            }
        }
    }

    static func unreadableFileAlert(title: String, things: String, startNewTitle: String, hasCopy: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        let copyLine = hasCopy ? "SaneClip left the file as it was and kept a copy next to it." : "SaneClip left the file as it was."
        alert.informativeText = copyLine +
            " If your Keychain is locked, unlock it and choose Try Again." +
            " Until the file opens, new \(things) are not saved when you quit."
        alert.addButton(withTitle: "Try Again")
        if hasCopy {
            alert.addButton(withTitle: "Show the Copy")
            alert.addButton(withTitle: startNewTitle)
        }
        let later = alert.addButton(withTitle: "Not Now")
        later.keyEquivalent = "\u{1b}"
        return alert
    }

    @objc private func warnAboutPlainPictures(_ notification: Notification) {
        let count = notification.object as? Int ?? 0
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some pictures are not encrypted yet"
        alert.informativeText = (count == 1 ? "1 saved picture" : "\(count) saved pictures") +
            " could not be encrypted. SaneClip will try again the next time it opens."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
