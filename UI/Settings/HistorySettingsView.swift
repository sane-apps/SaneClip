import AppKit
import LocalAuthentication
import SaneUI
import SwiftUI

struct HistorySettingsView: View {
    var licenseService: LicenseService?
    @State var settings = SettingsModel.shared
    private var isPro: Bool {
        licenseService?.isPro == true
    }

    private var historySizeChoices: [Int] {
        let currentChoice = SettingsModel.normalizedMaxHistorySize(settings.maxHistorySize)
        let allChoices = Set(SettingsModel.proHistorySizeChoices + [currentChoice])
        return allChoices.sorted { lhs, rhs in
            if SettingsModel.isUnlimitedHistorySize(lhs) {
                return false
            }
            if SettingsModel.isUnlimitedHistorySize(rhs) {
                return true
            }
            return lhs < rhs
        }
    }

    var body: some View {
        SaneSettingsPage {
            Text(String(localized: "History"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
            CompactSection(String(localized: "History Limits")) {
                CompactRow(SaneClipSettingsCopy.maximumItemsLabel) {
                    if isPro {
                        Picker("", selection: Binding(
                            get: { settings.maxHistorySize },
                            set: { settings.maxHistorySize = SettingsModel.normalizedMaxHistorySize($0) }
                        )) {
                            ForEach(historySizeChoices, id: \.self) { choice in
                                Text(SettingsModel.historySizeLabel(choice)).tag(choice)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.white)
                        .labelsHidden()
                        .fillsMenuWidth(fallback: .trailing)
                        .frame(width: 130)
                        .help("Pro keeps as much history as you configure, including unlimited.")
                    } else {
                        Button {
                            if let ls = licenseService {
                                ProUpsellWindow.show(feature: ProFeature.unlimitedHistory, licenseService: ls)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("50")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("•")
                                    .foregroundStyle(.white)
                                Text("100 / 500 / Unlimited")
                                    .foregroundStyle(.white)
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.proUnlock)
                                Text("Pro")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.proUnlock)
                            }
                        }
                        .buttonStyle(ClipActionButtonStyle())
                        .controlSize(.small)
                    }
                }
                CompactDivider()
                CompactRow(SaneClipSettingsCopy.autoDeleteAfterLabel) {
                    Picker("", selection: Binding(
                        get: { settings.autoExpireHours },
                        set: { settings.autoExpireHours = $0 }
                    )) {
                        Text(String(localized: "saneclip.settings.history.never", defaultValue: "Never")).tag(0)
                        Text(String(localized: "saneclip.settings.history.1_hour", defaultValue: "1 hour")).tag(1)
                        Text(String(localized: "saneclip.settings.history.24_hours", defaultValue: "24 hours")).tag(24)
                        Text(String(localized: "saneclip.settings.history.7_days", defaultValue: "7 days")).tag(168)
                        Text(String(localized: "saneclip.settings.history.30_days", defaultValue: "30 days")).tag(720)
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                    .labelsHidden()
                    .fillsMenuWidth(fallback: .trailing)
                    .frame(width: 130)
                    .help(SaneClipSettingsCopy.pinnedItemsHelp)
                }
            }

            CompactSection(SaneClipSettingsCopy.backupRestoreSectionTitle) {
                CompactRow(SaneClipSettingsCopy.historySectionTitle) {
                    if isPro {
                        HStack(spacing: 8) {
                            Button(SaneClipSettingsCopy.exportButtonTitle) {
                                (NSApp.delegate as? SaneClipAppDelegate)?.withHistoryAuth { exportHistory() }
                            }
                            .buttonStyle(ClipActionButtonStyle())
                            .controlSize(.small)

                            Button(SaneClipSettingsCopy.importButtonTitle) {
                                importHistory()
                            }
                            .buttonStyle(ClipActionButtonStyle())
                            .controlSize(.small)
                        }
                    } else {
                        Button {
                            if let ls = licenseService {
                                ProUpsellWindow.show(feature: ProFeature.exportImport, licenseService: ls)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(SaneClipSettingsCopy.exportImportLabel)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.proUnlock)
                                Text("Pro")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.proUnlock)
                            }
                        }
                        .buttonStyle(ClipActionButtonStyle())
                        .controlSize(.small)
                    }
                }
                CompactDivider()
                CompactRow(SaneClipSettingsCopy.settingsLabel) {
                    HStack(spacing: 8) {
                        Button(SaneClipSettingsCopy.exportButtonTitle) {
                            exportSettings()
                        }
                        .buttonStyle(ClipActionButtonStyle())
                        .controlSize(.small)

                        Button(SaneClipSettingsCopy.importButtonTitle) {
                            importSettings()
                        }
                        .buttonStyle(ClipActionButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            CompactSection(String(localized: "Storage Usage")) {
                StorageStatsView().padding(14)
            }
        }
        .onAppear { handleDeferredExportRequest() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsHistoryExportRequested)) { _ in
            handleDeferredExportRequest()
        }
    }

    func exportHistory() {
        guard let manager = ClipboardManager.shared else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "clipboard-history.json"
        panel.title = "Export Clipboard History"

        presentSavePanel(panel) { url in
            let alert = NSAlert()
            do {
                let summary = try manager.writeHistoryBackup(to: url)
                alert.messageText = "History Exported"
                alert.informativeText = SaneClipSettingsCopy.exportedHistoryMessage(
                    summary, historyIsEncrypted: settings.encryptHistory
                )
                alert.alertStyle = .informational
            } catch {
                alert.messageText = "Export Failed"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
            }
            alert.runModal()
        }
    }

    private func handleDeferredExportRequest() {
        guard SettingsWindowController.consumePendingAction(.historyExport) else { return }
        guard isPro else {
            if let licenseService {
                ProUpsellWindow.show(feature: ProFeature.exportImport, licenseService: licenseService)
            }
            return
        }
        exportHistory()
    }

    func importHistory() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import Clipboard History"
        panel.message = "Select a previously exported clipboard history file"

        presentOpenPanel(panel) { url in
            let summary: ClipboardManager.HistoryBackupSummary
            do {
                summary = try ClipboardManager.summaryOfBackup(at: url)
            } catch {
                showImportFailure(error)
                return
            }
            // Show merge/replace confirmation
            let alert = NSAlert()
            alert.messageText = "Import Clipboard History"
            alert.informativeText = SaneClipSettingsCopy.importQuestion(summary)
            alert.addButton(withTitle: "Merge")
            alert.addButton(withTitle: "Replace All")
            alert.addButton(withTitle: "Cancel")
            alert.alertStyle = .informational

            let response = alert.runModal()
            switch response {
            case .alertFirstButtonReturn: // Merge
                performImport(from: url, merge: true)
            case .alertSecondButtonReturn: // Replace
                guard let keepPins = askToKeepPins() else { return }
                performImport(from: url, merge: false, keepPins: keepPins)
            default:
                break
            }
        }
    }

    /// Replace All never drops a pin without asking. Nil means cancel.
    private func askToKeepPins() -> Bool? {
        let count = ClipboardManager.shared?.pinnedItems.count ?? 0
        guard count > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Keep your pinned clip?" : "Keep your \(count) pinned clips?"
        alert.informativeText = "Replace All deletes the clips you have now. Your pinned clips can stay."
        alert.addButton(withTitle: "Keep Pinned")
        alert.addButton(withTitle: "Delete Pinned").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        return switch alert.runModal() {
        case .alertFirstButtonReturn: true
        case .alertSecondButtonReturn: false
        default: nil
        }
    }

    private func showImportFailure(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Import Failed"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    func performImport(from url: URL, merge: Bool, keepPins: Bool = true) {
        guard let manager = ClipboardManager.shared else { return }
        let previousLimit = settings.maxHistorySize
        do {
            var damaged = 0
            let count = try manager.importHistory(from: url, merge: merge, keepPins: keepPins) { damaged = $0 }
            let newLimit = settings.maxHistorySize == previousLimit ? nil : settings.maxHistorySize
            let alert = Self.importResultAlert(count: count, merge: merge, damaged: damaged, newLimit: newLimit)
            alert.runModal()
        } catch {
            showImportFailure(error)
        }
    }

    static func importResultAlert(count: Int, merge: Bool, damaged: Int, newLimit: Int?) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = damaged > 0 ? "Import Finished with Missing Pictures" : "Import Successful"
        alert.informativeText = merge
            ? "Imported \(count) new items."
            : "Replaced history with \(count) items."
        if damaged > 0 {
            alert.informativeText += damaged == 1
                ? " One picture could not be opened. Its label was restored instead."
                : " \(damaged) pictures could not be opened. Their labels were restored instead."
        }
        if let newLimit {
            alert.informativeText += " Maximum items is now \(SettingsModel.historySizeLabel(newLimit)), so every clip fits."
        }
        alert.alertStyle = damaged > 0 ? .warning : .informational
        return alert
    }

    func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "saneclip-settings.json"
        panel.title = "Export Settings"

        presentSavePanel(panel) { url in
            do {
                let data = try settings.exportSettings()
                try data.write(to: url)
                let alert = NSAlert()
                alert.messageText = "Settings Exported"
                alert.informativeText = "Your settings have been saved."
                alert.alertStyle = .informational
                alert.runModal()
            } catch {
                let alert = NSAlert()
                alert.messageText = "Export Failed"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import Settings"
        panel.message = "Select a previously exported settings file"

        presentOpenPanel(panel) { url in
            do {
                let data = try Data(contentsOf: url)
                Task { @MainActor in
                    do {
                        try await settings.importSettings(from: data) {
                            let context = LAContext()
                            return (try? await context.evaluatePolicy(
                                .deviceOwnerAuthentication,
                                localizedReason: "Authenticate to import settings that reduce privacy protection or delete older clips."
                            )) == true
                        }
                        let alert = NSAlert()
                        alert.messageText = "Settings Imported"
                        alert.informativeText = "Your settings have been restored."
                        alert.alertStyle = .informational
                        alert.runModal()
                    } catch {
                        showImportFailure(error)
                    }
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Import Failed"
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.runModal()
            }
        }
    }
}
