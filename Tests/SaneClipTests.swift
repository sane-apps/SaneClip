import AppKit
import CloudKit
#if !APP_STORE
    import Sparkle
#endif
@testable import SaneClip
import SaneUI
import SwiftUI
import Testing

private final class MockKeychainService: KeychainServiceProtocol, @unchecked Sendable {
    private var bools: [String: Bool] = [:]
    private var strings: [String: String] = [:]

    func bool(forKey key: String) throws -> Bool? {
        bools[key]
    }

    func set(_ value: Bool, forKey key: String) throws {
        bools[key] = value
    }

    func string(forKey key: String) throws -> String? {
        strings[key]
    }

    func set(_ value: String, forKey key: String) throws {
        strings[key] = value
    }

    func delete(_ key: String) throws {
        bools.removeValue(forKey: key)
        strings.removeValue(forKey: key)
    }
}

@MainActor
private final class PreviewSyncCoordinator: SyncCoordinator {
    override func startSync() {
        syncStatus = .idle
    }

    override func stopSync(setStatusToDisabled: Bool = true) {
        if setStatusToDisabled {
            syncStatus = .disabled
        }
    }
}

struct SaneClipTests {
    private let renderBackdrop = Color(red: 0.06, green: 0.10, blue: 0.18)

    private func projectRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @MainActor
    private func makeTestImage(size: NSSize = NSSize(width: 120, height: 72)) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: NSRect(x: 12, y: 12, width: size.width - 24, height: size.height - 24),
                     xRadius: 8,
                     yRadius: 8).fill()
        image.unlockFocus()
        return image
    }

    @MainActor
    private func withClipboardManagerState(_ body: (ClipboardManager) throws -> Void) rethrows {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        try body(manager)
    }

    @Test("ClipboardItem preview truncates long text")
    func clipboardItemPreviewTruncation() {
        let longText = String(repeating: "a", count: 200)
        let item = ClipboardItem(content: .text(longText))

        #expect(item.preview.count == 103) // 100 chars + "..."
        #expect(item.preview.hasSuffix("..."))
    }

    @Test("ClipboardItem preview returns full short text")
    func clipboardItemPreviewShortText() {
        let shortText = "Hello, World!"
        let item = ClipboardItem(content: .text(shortText))

        #expect(item.preview == shortText)
    }

    @Test("ClipboardItem content hash is consistent")
    func clipboardItemContentHash() {
        let text = "Test content"
        let item1 = ClipboardItem(content: .text(text))
        let item2 = ClipboardItem(content: .text(text))

        #expect(item1.contentHash == item2.contentHash)
    }

    @Test("ClipboardItem stores source app info")
    func clipboardItemSourceApp() {
        let item = ClipboardItem(
            content: .text("Test"),
            sourceAppBundleID: "com.apple.Safari",
            sourceAppName: "Safari"
        )

        #expect(item.sourceAppBundleID == "com.apple.Safari")
        #expect(item.sourceAppName == "Safari")
    }

    @Test("ClipboardItem source app info is optional")
    func clipboardItemSourceAppOptional() {
        let item = ClipboardItem(content: .text("Test"))

        #expect(item.sourceAppBundleID == nil)
        #expect(item.sourceAppName == nil)
    }

    @Test("Clipboard item metadata is user readable")
    func clipboardItemMetadataIsUserReadable() {
        let item = ClipboardItem(content: .text("one two three"))

        #expect(item.stats == "3 words · 13 chars")
        #expect(item.timeAgo.contains("ago"))
        #expect(!item.stats.contains("wd"))
    }

    @Test("ClipboardItem image OCR sidecar is previewed and searchable")
    @MainActor
    func clipboardItemImageOCRSearch() {
        let item = ClipboardItem(
            content: .image(makeTestImage()),
            sourceAppName: "Screen Capture",
            title: "Receipt window",
            tags: ["receipt"],
            collection: "Captures",
            note: "Expense candidate",
            ocrText: "Invoice total $42.00\nSane Apps LLC"
        )

        #expect(item.ocrPreview == "Invoice total $42.00\nSane Apps LLC")
        #expect(item.stats.contains("OCR"))
        #expect(item.matchesSearch("invoice total"))
        #expect(item.matchesSearch("expense candidate"))
        #expect(item.matchesSearch("receipt window"))
        #expect(!item.matchesSearch("not present"))
    }

    @Test("SavedClipboardItem preserves OCR and decodes older history without it")
    func savedClipboardItemOCRBackwardCompatibility() throws {
        let oldJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "text": "[Image]",
          "timestamp": 0,
          "sourceAppName": "Screen Capture"
        }
        """
        let oldItem = try JSONDecoder().decode(SavedClipboardItem.self, from: Data(oldJSON.utf8))
        #expect(oldItem.ocrText == nil)

        let saved = try SavedClipboardItem(
            id: #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222")),
            text: "[Image]",
            timestamp: Date(timeIntervalSinceReferenceDate: 42),
            sourceAppName: "Screen Capture",
            imageThumbnailFilename: "thumb.jpg",
            imageDataFilename: "original.png",
            ocrText: "Recognized local text"
        )

        let encoded = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(SavedClipboardItem.self, from: encoded)
        #expect(decoded.ocrText == "Recognized local text")
        #expect(decoded.imageDataFilename == "original.png")
    }

    @Test("ClipboardManager imports captured image OCR within text limits")
    @MainActor
    func clipboardManagerImportsCapturedImageOCR() throws {
        let settings = SettingsModel.shared
        let originalTextLimit = settings.maxCaptureTextBytes
        defer { settings.maxCaptureTextBytes = originalTextLimit }
        settings.maxCaptureTextBytes = 64 * 1024

        try withClipboardManagerState { manager in
            try manager.importCapturedImage(
                makeTestImage(),
                sourceAppName: ClipboardManager.captureSourceAppName,
                ocrText: "  Captured receipt total $19.00  "
            )

            let item = try #require(manager.history.first)
            #expect(item.ocrText == "Captured receipt total $19.00")
            #expect(item.matchesSearch("receipt total"))
            #expect(item.sourceAppName == ClipboardManager.captureSourceAppName)
        }
    }

    @Test("ClipboardManager drops oversized OCR sidecars without dropping the image")
    @MainActor
    func clipboardManagerDropsOversizedImageOCRSidecar() throws {
        let settings = SettingsModel.shared
        let originalTextLimit = settings.maxCaptureTextBytes
        defer { settings.maxCaptureTextBytes = originalTextLimit }
        settings.maxCaptureTextBytes = 64 * 1024

        try withClipboardManagerState { manager in
            try manager.importCapturedImage(
                makeTestImage(),
                ocrText: String(repeating: "x", count: 64 * 1024 + 1)
            )

            let item = try #require(manager.history.first)
            #expect(item.ocrText == nil)
            guard case .image = item.content else {
                Issue.record("Expected captured image to remain in history")
                return
            }
        }
    }

    @Test("ClipboardManager image export filenames are safe")
    func clipboardManagerImageExportFilenameSanitizesTitles() {
        #expect(
            ClipboardManager.exportFilename(
                from: "Invoice/Total:$42?*",
                fallback: "SaneClip Capture",
                fileExtension: "png"
            ) == "InvoiceTotal42.png"
        )
        #expect(
            ClipboardManager.exportFilename(
                from: "[Image]",
                fallback: "SaneClip Capture",
                fileExtension: "png"
            ) == "SaneClip Capture.png"
        )
    }

    @Test("ClipboardManager joins multi-item plain text for capture")
    @MainActor
    func clipboardManagerJoinsMultiItemText() {
        let first = NSPasteboardItem()
        first.setString("100", forType: .string)
        let second = NSPasteboardItem()
        second.setString("200", forType: .string)
        let third = NSPasteboardItem()
        third.setString("300", forType: .string)

        let result = ClipboardManager.preferredTextForCapture(
            from: [first, second, third],
            sourceAppBundleID: nil
        )

        #expect(result == "100\n200\n300")
    }

    @Test("ClipboardManager prioritizes tabular text payloads")
    @MainActor
    func clipboardManagerPrefersTabularText() {
        let tsv = NSPasteboardItem()
        tsv.setString(
            "100\t200\n300\t400",
            forType: NSPasteboard.PasteboardType("public.tab-separated-values-text")
        )

        let result = ClipboardManager.preferredTextForCapture(
            from: [tsv],
            sourceAppBundleID: nil
        )

        #expect(result == "100\t200\n300\t400")
    }

    @Test("ClipboardManager uses plain text for known spreadsheet sources")
    @MainActor
    func clipboardManagerPrefersSpreadsheetPlainText() {
        let item = NSPasteboardItem()
        item.setString("100\n200\n300", forType: .string)

        let spreadsheetResult = ClipboardManager.preferredTextForCapture(
            from: [item],
            sourceAppBundleID: "com.microsoft.Excel"
        )
        #expect(spreadsheetResult == "100\n200\n300")

        let singleLine = NSPasteboardItem()
        singleLine.setString("just one cell", forType: .string)
        let nonSpreadsheetResult = ClipboardManager.preferredTextForCapture(
            from: [singleLine],
            sourceAppBundleID: "com.apple.Safari"
        )
        #expect(nonSpreadsheetResult == nil)
    }

    @Test("ClipboardManager prefers single-item multiline text even outside known spreadsheets")
    @MainActor
    func clipboardManagerPrefersSingleItemMultilineText() {
        let item = NSPasteboardItem()
        item.setString("100\n200\n300", forType: .string)

        let result = ClipboardManager.preferredTextForCapture(
            from: [item],
            sourceAppBundleID: "com.apple.Safari"
        )

        #expect(result == "100\n200\n300")
    }

    @Test("ClipboardManager extracts tabular text from HTML table payloads")
    @MainActor
    func clipboardManagerPrefersHTMLTableText() {
        let item = NSPasteboardItem()
        let html = """
        <table>
          <tr><th>Q1</th><th>Q2</th></tr>
          <tr><td>100</td><td>200</td></tr>
        </table>
        """
        item.setData(Data(html.utf8), forType: .html)

        let result = ClipboardManager.preferredTextForCapture(
            from: [item],
            sourceAppBundleID: "com.brave.Browser"
        )

        #expect(result == "Q1\tQ2\n100\t200")
    }

    @Test("ClipboardManager ignores non-tabular HTML payloads")
    @MainActor
    func clipboardManagerSkipsNonTabularHTML() {
        let item = NSPasteboardItem()
        let html = "<p>Hello <strong>world</strong></p>"
        item.setData(Data(html.utf8), forType: .html)

        let result = ClipboardManager.preferredTextForCapture(
            from: [item],
            sourceAppBundleID: "com.brave.Browser"
        )

        #expect(result == nil)
    }

    @Test("ClipboardManager accessibility prompt cooldown prevents loops")
    func clipboardManagerAccessibilityPromptCooldown() {
        let now = Date(timeIntervalSince1970: 1000)
        let future = now.addingTimeInterval(15)

        #expect(ClipboardManager.shouldShowAccessibilityPrompt(now: now, suppressedUntil: nil))
        #expect(!ClipboardManager.shouldShowAccessibilityPrompt(now: now, suppressedUntil: future))
        #expect(ClipboardManager.shouldShowAccessibilityPrompt(now: future, suppressedUntil: future))
    }

    @Test("ClipboardManager accessibility prompt copy is concise")
    func clipboardManagerAccessibilityPromptCopy() {
        #expect(ClipboardManager.accessibilityAlertTitle == "Auto-Paste Needs Access")
        #expect(ClipboardManager.accessibilityAlertMessage.contains("Clip copied."))
        #expect(!ClipboardManager.accessibilityAlertMessage.contains("Privacy & Security"))
    }

    @Test("History shortcuts stay disabled while a sheet is attached")
    func historyShortcutGateBlocksForAttachedSheet() {
        #expect(!HistoryShortcutGate.shouldHandleListShortcuts(hasAttachedSheet: true, firstResponder: nil))
    }

    @Test("History shortcuts stay disabled while text input is active")
    func historyShortcutGateBlocksForTextInput() {
        #expect(!HistoryShortcutGate.shouldHandleListShortcuts(hasAttachedSheet: false, firstResponderIsTextInput: true))
    }

    @Test("History shortcuts stay enabled for list navigation")
    func historyShortcutGateAllowsListNavigation() {
        #expect(HistoryShortcutGate.shouldHandleListShortcuts(hasAttachedSheet: false, firstResponder: nil))
    }

    @Test("Slash only redirects focus to search when text input is inactive")
    func historyShortcutSearchFocusGate() {
        #expect(HistoryShortcutGate.shouldFocusSearch(firstResponder: nil))
        #expect(!HistoryShortcutGate.shouldFocusSearch(firstResponderIsTextInput: true))
    }

    @Test("Single-instance guard keeps the oldest app and uses PID only for ties")
    func singleInstanceGuardLogic() {
        let now = Date(timeIntervalSince1970: 1_000)
        let earlier = now.addingTimeInterval(-10)
        let later = now.addingTimeInterval(10)

        // Only instance running → never quit (no false positive that would stop
        // the app from launching at all).
        #expect(
            SaneClipAppDelegate.shouldTerminateAsDuplicate(
                selfPID: 100,
                selfLaunchDate: now,
                otherInstances: []
            ) == false
        )

        // Launch date, not PID ordering, identifies the pre-existing instance.
        #expect(
            SaneClipAppDelegate.shouldTerminateAsDuplicate(
                selfPID: 10,
                selfLaunchDate: now,
                otherInstances: [(pid: Int32(90_000), launchDate: earlier)]
            )
        )
        #expect(
            !SaneClipAppDelegate.shouldTerminateAsDuplicate(
                selfPID: 90_000,
                selfLaunchDate: now,
                otherInstances: [(pid: Int32(10), launchDate: later)]
            )
        )

        // The mutual-suicide race: two copies launched at the same instant each
        // see the other. Exactly ONE (the lowest PID tiebreak) survives — never both
        // quit, never both stay.
        let a: Int32 = 100, b: Int32 = 200
        let aQuits = SaneClipAppDelegate.shouldTerminateAsDuplicate(
            selfPID: a,
            selfLaunchDate: now,
            otherInstances: [(pid: b, launchDate: now)]
        )
        let bQuits = SaneClipAppDelegate.shouldTerminateAsDuplicate(
            selfPID: b,
            selfLaunchDate: now,
            otherInstances: [(pid: a, launchDate: now)]
        )
        #expect(aQuits == false)
        #expect(bQuits == true)
        #expect(aQuits != bQuits) // exactly one survivor

        // Missing dates still retain a deterministic single survivor.
        #expect(
            !SaneClipAppDelegate.shouldTerminateAsDuplicate(
                selfPID: 10,
                selfLaunchDate: nil,
                otherInstances: [(pid: 20, launchDate: nil), (pid: 30, launchDate: nil)]
            )
        )
        #expect(
            SaneClipAppDelegate.shouldTerminateAsDuplicate(
                selfPID: 20,
                selfLaunchDate: nil,
                otherInstances: [(pid: 10, launchDate: nil), (pid: 30, launchDate: nil)]
            )
        )

        // The XCTest host is a separate executable, not a peer app instance.
        #expect(SaneClipAppDelegate.isRunningUnderTestHost(
            environment: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]
        ))
        #expect(SaneClipAppDelegate.isRunningUnderTestHost(environment: ["XCTestSessionIdentifier": "abc"]))
        #expect(!SaneClipAppDelegate.isRunningUnderTestHost(environment: [:]))

        #expect(SaneClipAppDelegate.isSaneClipBundleIdentifier("com.saneclip.app"))
        #expect(SaneClipAppDelegate.isSaneClipBundleIdentifier("com.saneclip.dev"))
        #expect(SaneClipAppDelegate.isSaneClipBundleIdentifier("com.saneclip.app-setapp"))
        #expect(!SaneClipAppDelegate.isSaneClipBundleIdentifier("com.saneclick.SaneClick"))
        #expect(!SaneClipAppDelegate.isSaneClipBundleIdentifier(nil))
    }

    @Test("Single-instance arbitration runs before setup and repeats after Launch Services registration")
    func singleInstanceLifecycleCoverage() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let guardSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipAppDelegate+SingleInstance.swift"),
            encoding: .utf8
        )

        let launchStart = try #require(appSource.range(of: "func applicationDidFinishLaunching"))
        let setupStart = try #require(
            appSource.range(of: "setupApp()", range: launchStart.lowerBound ..< appSource.endIndex)
        )
        let launchPrefix = appSource[launchStart.lowerBound ..< setupStart.lowerBound]
        #expect(launchPrefix.contains("guard !ClipPreferences.isTestHost else { return }"))
        #expect(launchPrefix.contains("guard !terminateDuplicateIfNeeded() else { return }"))
        #expect(guardSource.contains("func applicationWillFinishLaunching"))
        #expect(guardSource.contains("_ = terminateDuplicateIfNeeded()"))
        #expect(guardSource.contains("let activationResult = Self.activateExistingInstance()"))
        #expect(guardSource.contains("guard activationResult != .noSurvivor else"))
        #expect(guardSource.contains("survivorAfterAttempt?.isTerminated == false ? .survivorStillRunning : .noSurvivor"))
    }

    @Test("Xcode Run uses the canonical Developer ID Release configuration")
    func xcodeRunUsesSignedReleaseRuntime() throws {
        let projectSource = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("project.yml"),
            encoding: .utf8
        )

        let saneClipScheme = try #require(projectSource.range(of: "  SaneClip:\n"))
        let nextScheme = projectSource.range(
            of: "\n  SaneClip-AppStore:",
            range: saneClipScheme.upperBound..<projectSource.endIndex
        )
        let schemeEnd = nextScheme?.lowerBound ?? projectSource.endIndex
        let schemeSource = projectSource[saneClipScheme.lowerBound..<schemeEnd]
        #expect(schemeSource.contains("run:\n      config: Release"))
        #expect(!schemeSource.contains("run:\n      config: Debug"))
    }

    @Test("Manual update fallback only triggers for actionable Sparkle failures")
    func manualUpdateFallbackGate() {
        let installError = NSError(domain: SUSparkleErrorDomain, code: Int(SparkleErrorCode.installation.rawValue))
        let appcastParseError = NSError(domain: SUSparkleErrorDomain, code: Int(SparkleErrorCode.appcastParse.rawValue))
        let noUpdateError = NSError(domain: SUSparkleErrorDomain, code: Int(SparkleErrorCode.noUpdate.rawValue))
        let otherDomainError = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)

        #expect(UpdateService.shouldOfferManualDownloadFallback(for: installError, updateCheck: .updates))
        #expect(UpdateService.shouldOfferManualDownloadFallback(for: appcastParseError, updateCheck: .updates))
        #expect(!UpdateService.shouldOfferManualDownloadFallback(for: noUpdateError, updateCheck: .updates))
        #expect(!UpdateService.shouldOfferManualDownloadFallback(for: installError, updateCheck: .updatesInBackground))
        #expect(!UpdateService.shouldOfferManualDownloadFallback(for: otherDomainError, updateCheck: .updates))

        // "You're up to date" is a routine result, not a failure — it must be
        // recognized so it's logged quietly instead of as an error.
        #expect(UpdateService.isRoutineNoUpdate(noUpdateError))
        #expect(!UpdateService.isRoutineNoUpdate(installError))
        #expect(!UpdateService.isRoutineNoUpdate(otherDomainError))
    }

    @Test("Sparkle updater stays disabled for XCTest host runs")
    func sparkleUpdaterSkipsXCTestHosts() {
        #expect(UpdateService.shouldInitialize(environment: [:]))
        #expect(!UpdateService.shouldInitialize(environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]))
        #expect(!UpdateService.shouldInitialize(environment: ["XCTestSessionIdentifier": "session-id"]))
    }

    @Test("Sparkle test feed override only accepts non-empty values")
    func sparkleTestFeedOverride() {
        #expect(UpdateService.testFeedOverride(environment: [:]) == nil)
        #expect(UpdateService.testFeedOverride(environment: [UpdateService.testFeedOverrideKey: ""]) == nil)
        #expect(UpdateService.testFeedOverride(environment: [UpdateService.testFeedOverrideKey: "  "]) == nil)
        #expect(
            UpdateService.testFeedOverride(
                environment: [UpdateService.testFeedOverrideKey: " http://127.0.0.1:38890/appcast.xml "]
            ) == "http://127.0.0.1:38890/appcast.xml"
        )
    }

    @Test("Sparkle auto-check-on-launch test hook is opt-in")
    func sparkleAutoCheckOnLaunchFlag() {
        #expect(!UpdateService.shouldAutoCheckOnLaunch(environment: [:]))
        #expect(UpdateService.shouldAutoCheckOnLaunch(environment: [UpdateService.autoCheckOnLaunchKey: "1"]))
        #expect(!UpdateService.shouldAutoCheckOnLaunch(environment: [UpdateService.autoCheckOnLaunchKey: "0"]))
    }

    @Test("Sparkle cache maintenance targets the per-user Sparkle cache folders")
    func sparkleCacheMaintenancePaths() {
        let homeURL = URL(fileURLWithPath: "/tmp/saneclip-home", isDirectory: true)
        let urls = SparkleCacheMaintenance.staleArtifactURLs(
            bundleIdentifier: "com.saneclip.app",
            homeDirectoryURL: homeURL
        )

        #expect(urls.map(\.path) == [
            "/tmp/saneclip-home/Library/Caches/com.saneclip.app/org.sparkle-project.Sparkle/Launcher",
            "/tmp/saneclip-home/Library/Caches/com.saneclip.app/org.sparkle-project.Sparkle/Installation",
            "/tmp/saneclip-home/Library/Caches/com.saneclip.app/org.sparkle-project.Sparkle/PersistentDownloads"
        ])
    }

    @Test("Manual update check clears stale Sparkle cache artifacts")
    func sparkleCacheMaintenanceClearsArtifacts() throws {
        let fileManager = FileManager.default
        let homeURL = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: homeURL, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: homeURL) }

        let staleFolders = SparkleCacheMaintenance.staleArtifactURLs(
            bundleIdentifier: "com.saneclip.app",
            homeDirectoryURL: homeURL
        )
        for folder in staleFolders {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("stale".utf8).write(to: folder.appendingPathComponent("artifact.txt"))
        }

        let removed = UpdateService.clearStaleSparkleArtifacts(
            bundleIdentifier: "com.saneclip.app",
            fileManager: fileManager,
            homeDirectoryURL: homeURL
        )

        #expect(Set(removed) == Set(["Launcher", "Installation", "PersistentDownloads"]))
        #expect(staleFolders.allSatisfy { !fileManager.fileExists(atPath: $0.path) })
    }

    @Test("Sparkle orphan helper detection only matches this app's cached Updater.app")
    func sparkleOrphanUpdaterDetectionIsScoped() {
        let ours = URL(
            fileURLWithPath: "/Users/sj/Library/Caches/com.saneclip.app/org.sparkle-project.Sparkle/Launcher/abc/Updater.app",
            isDirectory: true
        )
        let pipit = URL(
            fileURLWithPath: "/Users/sj/Library/Caches/com.pxkan.pipit2/org.sparkle-project.Sparkle/Launcher/abc/Updater.app",
            isDirectory: true
        )
        let unrelated = URL(fileURLWithPath: "/Applications/SaneClip.app", isDirectory: true)

        #expect(
            SparkleCacheMaintenance.isOrphanedSparkleUpdaterApp(
                bundleURL: ours,
                bundleIdentifier: "com.saneclip.app"
            )
        )
        #expect(
            !SparkleCacheMaintenance.isOrphanedSparkleUpdaterApp(
                bundleURL: pipit,
                bundleIdentifier: "com.saneclip.app"
            )
        )
        #expect(
            !SparkleCacheMaintenance.isOrphanedSparkleUpdaterApp(
                bundleURL: unrelated,
                bundleIdentifier: "com.saneclip.app"
            )
        )
    }

    @Test("Sparkle launch path clears idle helpers without a duplicate immediate background check")
    func sparkleLaunchAvoidsDuplicateBackgroundCheck() throws {
        let source = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Services/UpdateService.swift"),
            encoding: .utf8
        )
        #expect(source.contains("Cleared stale Sparkle cache artifacts at launch"))
        #expect(source.contains("terminateOrphanedSparkleHelpers"))
        #expect(source.contains("cleanupIdleSparkleHelpers(reason: \"no update available\")"))
        #expect(!source.contains("updater.checkForUpdatesInBackground()"))
    }

    @Test("Sandboxed direct build enables Sparkle installer launcher service")
    func sparkleInstallerLauncherServiceEnabledInInfoPlist() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plistURL = repoRoot.appendingPathComponent("SaneClip/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        )

        #expect(plist["SUEnableInstallerLauncherService"] as? Bool == true)
    }

    @Test("Setapp and App Store builds strip Sparkle installer launcher service")
    func nonDirectBuildsStripSparkleInstallerLauncherService() throws {
        let projectSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("project.yml"),
            encoding: .utf8
        )

        #expect(
            projectSource.components(
                separatedBy: #"PlistBuddy -c "Delete :SUEnableInstallerLauncherService""#
            ).count >= 3
        )
    }

    @Test("SaneUI resolves from the published package so release source builds are portable")
    func saneUIUsesPublishedRemotePackage() throws {
        let repoRoot = projectRootURL()
        let projectSource = try String(
            contentsOf: repoRoot.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        let xcodeProjectSource = try String(
            contentsOf: repoRoot.appendingPathComponent("SaneClip.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        let resolvedPackages = try String(
            contentsOf: repoRoot.appendingPathComponent(
                "SaneClip.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
            ),
            encoding: .utf8
        )

        let lock = try #require(JSONSerialization.jsonObject(with: Data(resolvedPackages.utf8)) as? [String: Any])
        let pins = try #require(lock["pins"] as? [[String: Any]])
        let saneUIPin = try #require(pins.first { $0["identity"] as? String == "saneui" })
        let state = try #require(saneUIPin["state"] as? [String: Any])
        let saneUIRevision = try #require(state["revision"] as? String)
        #expect(saneUIRevision.count == 40 && saneUIRevision.allSatisfy(\.isHexDigit))
        #expect(projectSource.contains("url: https://github.com/sane-apps/SaneUI.git"))
        #expect(projectSource.contains("revision: \(saneUIRevision)"))
        #expect(!projectSource.contains("path: ../../infra/SaneUI"))
        #expect(xcodeProjectSource.contains("XCRemoteSwiftPackageReference \"SaneUI\""))
        #expect(xcodeProjectSource.contains("repositoryURL = \"https://github.com/sane-apps/SaneUI.git\";"))
        #expect(xcodeProjectSource.contains("revision = \(saneUIRevision);"))
        #expect(!xcodeProjectSource.contains("XCLocalSwiftPackageReference \"../../infra/SaneUI\""))
        #expect(resolvedPackages.contains("\"identity\" : \"saneui\""))
        #expect(resolvedPackages.contains("\"location\" : \"https://github.com/sane-apps/SaneUI.git\""))
        #expect(resolvedPackages.contains("\"revision\" : \"\(saneUIRevision)\""))
    }

    #if !APP_STORE && !SETAPP
        @Test("Finder never reveals a translocated bundle or a sandbox Downloads folder")
        @MainActor
        func finderTargets() {
            let temporary = URL(fileURLWithPath: "/private/var/folders/xx/T/AppTranslocation/fixture/d/SaneClip.app")
            #expect(SaneAppMover.finderTarget(for: temporary) == .downloads)
            for path in ["/Users/test/Downloads/SaneClip.app", "/Applications/SaneClip.app"] {
                let bundle = URL(fileURLWithPath: path)
                #expect(SaneAppMover.finderTarget(for: bundle) == .reveal(bundle))
            }
            #expect(SaneInstallLocation.isInApplicationsDirectory("/Applications/SaneClip.app"))
            var opened: [URL] = []
            SaneAppMover.openDownloads { opened.append($0); return false }
            #expect(opened.map(\.lastPathComponent) == ["Downloads", "Applications"])
            #expect(!opened.contains { $0.path.contains("/Library/Containers/") })
            opened = []
            SaneAppMover.openDownloads { opened.append($0); return true }
            #expect(opened.map(\.lastPathComponent) == ["Downloads"])
        }

        @Test("Both Finder guidance choices return to setup without copying or opening an installed app")
        @MainActor
        func finderGuidanceContinues() {
            for free in [true, false] {
                for choice: NSApplication.ModalResponse in [.alertFirstButtonReturn, .alertSecondButtonReturn, .abort] {
                    var revealed = false
                    var presented = false
                    SaneAppMover.showGuidance(destinationFree: free, present: { alert in
                        presented = true
                        #expect(alert.buttons.map { $0.title } == ["Show in Finder", "Not Now"])
                        #expect(alert.informativeText.contains("drag SaneClip into Applications"))
                        #expect(alert.informativeText.contains("If SaneClip is already there") == !free)
                        return choice
                    }, reveal: { revealed = true })
                    #expect(presented)
                    #expect(revealed == (choice == .alertFirstButtonReturn))
                }
            }
        }

        @Test("A first install leaves existing copies and links alone")
        func applicationMoverRequiresFreeDestinations() throws {
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: root) }
            let candidates = SaneApplicationMover.destinationCandidates(
                appBundleName: "SaneClip.app", homeDirectory: root.path,
                systemApplicationsDirectory: root.appendingPathComponent("System").path
            )
            #expect(candidates.count == 2)
            #expect(SaneAppMover.destinationsAreFree(candidates))
            for candidate in candidates {
                try files.createDirectory(at: candidate.url, withIntermediateDirectories: true)
                let sentinel = candidate.url.appendingPathComponent("keep")
                try Data([4, 2]).write(to: sentinel, options: .withoutOverwriting)
                #expect(!SaneAppMover.destinationsAreFree(candidates))
                #expect(try Data(contentsOf: sentinel) == Data([4, 2]))
                try files.removeItem(at: candidate.url)
                try files.createSymbolicLink(at: candidate.url, withDestinationURL: root.appendingPathComponent("absent"))
                #expect(!SaneAppMover.destinationsAreFree(candidates))
                #expect(try files.destinationOfSymbolicLink(atPath: candidate.url.path).hasSuffix("absent"))
                try files.removeItem(at: candidate.url)
            }
            let code = try String(contentsOf: projectRootURL().appendingPathComponent("DirectDistributionSupport.swift"), encoding: .utf8)
            #expect(!code.contains("SaneApplicationMover.moveToApplicationsFolderIfNeeded"))
            for forbidden in ["removeItem(", "administrator privileges", "osascript", "/bin/rm"] {
                #expect(!code.contains(forbidden))
            }
        }
    #endif

    @Test("The hosted process has an independent preferences domain")
    @MainActor
    func settingsCannotChangeTheInstalledCopy() throws {
        #expect(ClipPreferences.isTestHost)
        #expect(ClipPreferences.isIsolated)
        let preferences = ClipPreferences.current
        try #require(preferences !== UserDefaults.standard)
        let key = "saneclip-fixture-" + UUID().uuidString
        defer { preferences.removeObject(forKey: key) }
        preferences.set(true, forKey: key)
        #expect(ClipPreferences.current.bool(forKey: key))
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        let manager = ClipboardManager()
        #expect(manager.history.isEmpty)
        #expect(manager.pasteStack.isEmpty)
        #expect(manager.pinnedItems.isEmpty)
        #expect(!manager.copyTextWithoutPaste("test only"))
        let keychain = NonBlockingKeychainService.appLicenseKeychain()
        try keychain.set(true, forKey: key)
        defer { try? keychain.delete(key) }
        #expect(try keychain.bool(forKey: key) == true)
        #expect(try NonBlockingKeychainService.appLicenseKeychain().bool(forKey: key) == nil)
    }

    @Test("Release documentation uses the guarded end-to-end pipeline")
    func releaseDocumentationUsesGuardedPipeline() throws {
        let repoRoot = projectRootURL()
        let agentsSource = try String(contentsOf: repoRoot.appendingPathComponent("AGENTS.md"), encoding: .utf8)
        let developmentSource = try String(contentsOf: repoRoot.appendingPathComponent("DEVELOPMENT.md"), encoding: .utf8)

        #expect(agentsSource.contains("release_preflight"))
        #expect(agentsSource.contains("--version X.Y.Z --notes \"...\" --deploy"))
        #expect(developmentSource.contains("./scripts/SaneMaster.rb release_preflight"))
        #expect(developmentSource.contains("./scripts/SaneMaster.rb appstore_preflight"))
        #expect(developmentSource.contains("--project \"$(pwd)\" --full --version X.Y.Z --notes \"...\" --deploy"))
        #expect(!developmentSource.contains("npx wrangler r2 object put"))
    }

    @Test("Public bundle copy is consistent and avoids unverified claims")
    func publicBundleCopyIsConsistentAndVerifiable() throws {
        let repoRoot = projectRootURL()
        let websiteSource = try String(contentsOf: repoRoot.appendingPathComponent("docs/index.html"), encoding: .utf8)
        let supportSource = try String(contentsOf: repoRoot.appendingPathComponent("docs/support.html"), encoding: .utf8)
        let readmeSource = try String(contentsOf: repoRoot.appendingPathComponent("README.md"), encoding: .utf8)
        let changelogSource = try String(contentsOf: repoRoot.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)

        #expect(websiteSource.contains("Get the SaneApps Everything Bundle for $34.99 once"))
        #expect(readmeSource.contains("SaneApps Everything Bundle"))
        #expect(changelogSource.contains("SaneApps Bundle activates SaneClip Pro"))
        #expect(!websiteSource.contains("SaneApps Bundle"))
        #expect(!websiteSource.contains("only</em> clipboard manager"))
        #expect(!websiteSource.contains("1,800+ Downloads/Month"))
        #expect(websiteSource.contains("<section class=\"comparison\" id=\"compare\" hidden>"))
        #expect(websiteSource.contains("data-legacy-testimonials=\"unpublished\" hidden"))
        #expect(!supportSource.contains("Settings > Export Data"))
        #expect(!supportSource.contains("Settings > Import Data"))
        #expect(supportSource.contains("The iPhone and iPad companion does not include JSON export or import controls."))
        #expect(supportSource.contains("In the direct Mac build, Accessibility enables one-click paste"))
    }

    @Test("App Store metadata describes the current App Store lane")
    func appStoreMetadataDescribesCurrentAppStoreLane() throws {
        let manifest = try String(
            contentsOf: projectRootURL().appendingPathComponent(".saneprocess"),
            encoding: .utf8
        )

        #expect(manifest.contains("Copying a damaged or empty picture no longer makes SaneClip quit."))
        #expect(!manifest.contains("Improves history focus after pasting with keep-open enabled"))
        #expect(manifest.contains("No external checkout links or license keys are used in the App Store build."))
    }

    @Test("Mac builds regenerate a Setapp-ready app icon")
    func macBuildRegeneratesSetappReadyAppIcon() throws {
        let projectSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        let iconCatalog = try String(
            contentsOf: projectRootURL()
                .appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/Contents.json"),
            encoding: .utf8
        )

        #expect(projectSource.contains("iconutil -c icns"))
        #expect(projectSource.contains("AppIcon.icns must include at least a 512px representation"))
        #expect(projectSource.contains("icon_512x512.png"))
        #expect(projectSource.contains("icon_512x512@2x.png"))
        #expect(iconCatalog.contains("\"size\" : \"512x512\"") || iconCatalog.contains("\"size\":\"512x512\""))
    }

    @Test("Setapp builds are universal for Intel and Apple silicon review machines")
    func setappBuildsDeclareUniversalArchitectures() throws {
        let projectSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("project.yml"),
            encoding: .utf8
        )

        #expect(projectSource.contains("ProdDebug-Setapp:"))
        #expect(projectSource.contains("Release-Setapp:"))
        #expect(projectSource.contains(#"ARCHS: "$(ARCHS_STANDARD)""#))
        #expect(projectSource.contains(#"VALID_ARCHS: "arm64 x86_64""#))
        #expect(projectSource.contains(#"Add :MPSupportedArchitectures:0 string arm64"#))
        #expect(projectSource.contains(#"Add :MPSupportedArchitectures:1 string x86_64"#))
    }

    @Test("Setapp build tells SaneUI it is the Setapp channel so onboarding drops pricing and pings stop")
    func setappBuildMarksSaneUIDistributionChannel() throws {
        // SaneUI decides Setapp at run time from SaneDistributionChannel; the shared Info.plist says
        // "direct", so the Setapp branch of the build script must rewrite it in the built bundle.
        let projectSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        let setappBranch = try #require(projectSource.range(
            of: #"elif [ "$CONFIGURATION" == "ProdDebug-Setapp" ] || [ "$CONFIGURATION" == "Release-Setapp" ]; then"#
        ))
        let branchBody = projectSource[setappBranch.upperBound...].prefix(600)
        #expect(branchBody.contains(#"PlistBuddy -c "Set :SaneDistributionChannel setapp""#))
        #expect(projectSource.contains("revision: 204ff0b799127107bd7dc1abc6476fd8051966b6"))
    }

    @Test("No channel sends usage pings or stores ping markers (owner, 17 Dec 2026)")
    func noChannelSendsUsagePings() throws {
        // Usage events are off in direct, App Store and Setapp builds alike. The pinned SaneUI
        // (389ec1f or later) makes EventTracker a no-op; the app must not call it or keep markers.
        let root = projectRootURL()
        var checked = 0
        let skip = ["Tests", "outputs", "build", ".build", "DerivedData", "scripts", "docs"]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            Issue.record("no files"); return
        }
        for case let file as URL in files {
            let relative = file.path.replacingOccurrences(of: root.path + "/", with: "")
            if skip.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
                files.skipDescendants(); continue
            }
            guard file.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("EventTracker"), "\(relative)")
            #expect(!text.contains("dist.saneapps.com"), "\(relative)")
            #expect(!text.contains("api/event"), "\(relative)")
            checked += 1
        }
        #expect(checked > 40)
    }

    @Test("Setapp build is at least 2331 (above the 2330 build in review) and never below the direct build")
    func setappBuildNumberBumped() throws {
        // release.sh rewrites every CURRENT_PROJECT_VERSION line on a direct release, so this checks
        // order, not one frozen number: later releases keep passing.
        let projectSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        func builds(after prefix: String) -> [Int] {
            let pattern = prefix + #"\n\s+CURRENT_PROJECT_VERSION: "(\d+)""#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            let range = NSRange(projectSource.startIndex..., in: projectSource)
            return regex.matches(in: projectSource, range: range).compactMap { match in
                Range(match.range(at: 1), in: projectSource).flatMap { Int(projectSource[$0]) }
            }
        }
        // The SaneClip target's base settings: bundle ID, then MARKETING_VERSION, then the direct build.
        let direct = try #require(builds(
            after: #"PRODUCT_BUNDLE_IDENTIFIER: com\.saneclip\.app\n\s+MARKETING_VERSION: "[^"]+""#
        ).first)
        #expect(direct >= 2329)
        for bundleID in ["com.saneclip.app-setapp", "com.saneclip.app-setapp.widgets"] {
            let setapp = builds(after: "PRODUCT_BUNDLE_IDENTIFIER: " + NSRegularExpression.escapedPattern(for: bundleID))
            #expect(setapp.count == 2, "\(bundleID) needs its own build number in ProdDebug-Setapp and Release-Setapp")
            #expect(setapp.allSatisfy { $0 >= 2331 && $0 >= direct })
        }
    }

    @Test("Setapp Framework is pinned to exactly 5.6.0 (Setapp review needs 5.5.1 or later)")
    func setappFrameworkPinnedTo560() throws {
        let root = projectRootURL()
        let projectSource = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        let pin = try #require(projectSource.range(
            of: #"Setapp:\n\s+url: https://github\.com/MacPaw/Setapp-framework\.git\n\s+exactVersion: 5\.6\.0\n"#,
            options: .regularExpression
        ))
        #expect(!pin.isEmpty)
        let resolvedURL = root.appendingPathComponent("SaneClip.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        let resolved = try JSONSerialization.jsonObject(with: Data(contentsOf: resolvedURL)) as? [String: Any]
        let pins = try #require(resolved?["pins"] as? [[String: Any]])
        let setapp = try #require(pins.first { ($0["identity"] as? String) == "setapp-framework" })
        let state = try #require(setapp["state"] as? [String: Any])
        #expect(state["version"] as? String == "5.6.0")
    }

    @Test("Sandboxed direct build grants Sparkle installer mach lookup exceptions")
    func sparkleInstallerMachLookupExceptionsPresent() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let entitlementsURL = repoRoot.appendingPathComponent("SaneClip/SaneClip.entitlements")
        let entitlementsData = try Data(contentsOf: entitlementsURL)
        let entitlements = try #require(
            PropertyListSerialization.propertyList(from: entitlementsData, format: nil) as? [String: Any]
        )
        let machLookupNames = Set(
            (entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] as? [String]) ?? []
        )

        #expect(machLookupNames.contains("$(PRODUCT_BUNDLE_IDENTIFIER)-spki"))
        #expect(machLookupNames.contains("$(PRODUCT_BUNDLE_IDENTIFIER)-spks"))
    }

    @Test("Appcast forces pre-2208 builds onto the manual download path")
    func sparkleAppcastProtectsPreInstallerLauncherBuilds() throws {
        let repoRoot = projectRootURL()
        let appcastURL = repoRoot.appendingPathComponent("docs/appcast.xml")
        let appcast = try String(contentsOf: appcastURL, encoding: .utf8)
        let latestItemRange = try #require(
            appcast.range(of: #"<item>\s*<title>2\.2\.12</title>[\s\S]*?</item>"#, options: .regularExpression)
        )
        let latestItem = String(appcast[latestItemRange])

        #expect(latestItem.contains("<title>2.2.12</title>"))
        #expect(latestItem.contains("<link>https://saneclip.com/download</link>"))
        #expect(latestItem.contains("<sparkle:version>2212</sparkle:version>"))
        #expect(latestItem.contains("<sparkle:shortVersionString>2.2.12</sparkle:shortVersionString>"))
        #expect(latestItem.contains("<sparkle:informationalUpdate>"))
        #expect(latestItem.contains("<sparkle:belowVersion>2208</sparkle:belowVersion>"))
    }

    @Test("Website download CTAs route through the manual install guide")
    func websiteDownloadCtasUseManualGuide() throws {
        let repoRoot = projectRootURL()
        let indexURL = repoRoot.appendingPathComponent("docs/index.html")
        let indexSource = try String(contentsOf: indexURL, encoding: .utf8)

        #expect(indexSource.contains("href=\"/download\" class=\"mobile-nav-cta\""))
        #expect(indexSource.contains("href=\"/download\" class=\"pricing-cta pricing-cta-pro\""))
        #expect(indexSource.contains("href=\"/download\" class=\"sustainability-option\""))
        #expect(!indexSource.contains("https://dist.saneclip.com/updates/SaneClip-2.2.12.zip\" class=\"pricing-cta pricing-cta-free\""))
    }

    @Test("Download guide warns against duplicate app installs")
    func manualDownloadGuideWarnsAboutDuplicateApps() throws {
        let repoRoot = projectRootURL()
        let downloadURL = repoRoot.appendingPathComponent("docs/download.html")
        let downloadSource = try String(contentsOf: downloadURL, encoding: .utf8)

        #expect(downloadSource.contains("Do <strong>not</strong> unzip SaneClip directly inside <code>/Applications</code>."))
        #expect(downloadSource.contains("choose <strong>Replace</strong>"))
        // A soft break in a long path does not change the displayed instructions.
        #expect(downloadSource.replacingOccurrences(of: "<wbr>", with: "").contains("delete the extra one and keep only <code>/Applications/SaneClip.app</code>"))
        #expect(downloadSource.contains("fetch('/appcast.xml'"))
    }

    @Test("Public release links follow the published appcast while the next version is prepared")
    func publicReleaseLinksAndMetadataUseProjectMarketingVersion() throws {
        let repoRoot = projectRootURL()
        let projectSource = try String(contentsOf: repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
        let targets = try #require(projectSource.components(separatedBy: "\ntargets:\n").last)
        var platform = ""
        var versions: [String: Set<String>] = [:]
        for line in targets.split(separator: "\n") {
            if line.hasPrefix("    platform: ") { platform = line.dropFirst("    platform: ".count).trimmingCharacters(in: .whitespaces) }
            if line.contains("MARKETING_VERSION:") {
                let version = line.split(separator: ":")[1].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                versions[platform, default: []].insert(version)
            }
        }
        #expect(versions["macOS"]?.count == 1)
        #expect(versions["iOS"]?.count == 1)
        let candidateVersion = try #require(versions["macOS"]?.first)
        let appcast = try XMLDocument(contentsOf: repoRoot.appendingPathComponent("docs/appcast.xml"))
        let enclosure = try #require(appcast.nodes(forXPath: "/rss/channel/item[1]/enclosure").first as? XMLElement)
        let releaseVersion = try #require(enclosure.attribute(forName: "sparkle:shortVersionString")?.stringValue)
        #expect(!releaseVersion.isEmpty)
        #expect(candidateVersion.compare(releaseVersion, options: .numeric) != .orderedAscending)
        let indexSource = try String(contentsOf: repoRoot.appendingPathComponent("docs/index.html"), encoding: .utf8)
        let downloadSource = try String(contentsOf: repoRoot.appendingPathComponent("docs/download.html"), encoding: .utf8)
        let readmeSource = try String(contentsOf: repoRoot.appendingPathComponent("README.md"), encoding: .utf8)

        #expect(indexSource.contains("\"softwareVersion\": \"\(releaseVersion)\""))
        #expect(indexSource.contains("SaneClip-\(releaseVersion).zip"))
        #expect(downloadSource.contains("SaneClip-\(releaseVersion).zip"))
        #expect(readmeSource.contains("Current macOS Direct Download: v\(releaseVersion)"))
        #expect(readmeSource.contains("go.saneapps.com/buy/bundle"))
    }

    @Test("iPhone settings restore the App Store screenshot accent lane")
    func iPhoneSettingsSourceMatchesScreenshotLane() throws {
        let repoRoot = projectRootURL()
        let settingsURL = repoRoot.appendingPathComponent("iOS/Views/SettingsTab.swift")
        let settingsSource = try String(contentsOf: settingsURL, encoding: .utf8)

        #expect(settingsSource.contains("labelColor: Color = .clipBlue"))
        #expect(settingsSource.contains("Link(destination: URL(string: \"https://saneclip.com\")!)"))
        #expect(settingsSource.contains("https://saneclip.com/support"))
        #expect(settingsSource.contains("SaneFeedbackView(diagnosticsService: .shared)"))
        #expect(!settingsSource.contains("View Issues"))
        #expect(settingsSource.contains("Report a Bug"))
    }

    @Test("iPhone screenshot mode keeps history chrome aligned with App Store assets")
    func screenshotModeHistoryChromeMatchesAssetLane() throws {
        let repoRoot = projectRootURL()
        let historyURL = repoRoot.appendingPathComponent("iOS/Views/HistoryTab.swift")
        let historySource = try String(contentsOf: historyURL, encoding: .utf8)
        let viewModelSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel.swift"),
            encoding: .utf8
        )

        #expect(historySource.contains(".navigationTitle(\"History\")"))
        #expect(historySource.contains("if !isScreenshotMode"))
        #expect(historySource.contains("viewModel.isShowingDemoData, !isScreenshotMode"))
        #expect(viewModelSource.contains("if LaunchOptions.isScreenshotMode()"))
        #expect(viewModelSource.contains("history = []"))
        #expect(viewModelSource.contains("Normal users should see a truthful empty/setup state"))
    }

    @Test("iPhone sync refreshes automatically while foregrounded")
    func iPhoneSyncRefreshesAutomaticallyWhileForegrounded() throws {
        let repoRoot = projectRootURL()
        let appSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/SaneClipIOSApp.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("@Environment(\\.scenePhase)"))
        #expect(appSource.contains("viewModel.beginAutomaticSync()"))
        #expect(appSource.contains("await viewModel.refreshFromSyncIfEnabled()"))
        #expect(appSource.contains("viewModel.endAutomaticSync()"))
        #expect(viewModelSource.contains("private static let automaticSyncInterval: Duration = .seconds(8)"))
        #expect(viewModelSource.contains("func beginAutomaticSync()"))
        #expect(viewModelSource.contains("await coordinator.syncNow(byHand: byHand)"))
    }

    @Test("iPhone clipboard import exposes a pending save affordance")
    func iPhoneClipboardImportShowsPendingAffordance() throws {
        let repoRoot = projectRootURL()
        let historySource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/HistoryTab.swift"),
            encoding: .utf8
        )
        let importSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel+ClipboardImport.swift"),
            encoding: .utf8
        )

        #expect(historySource.contains("pendingClipboardCard"))
        #expect(historySource.contains("viewModel.hasPendingClipboardContent, !isScreenshotMode"))
        #expect(historySource.contains("viewModel.pendingClipboardTitle"))
        #expect(historySource.contains("viewModel.pendingClipboardSubtitle"))
        #expect(historySource.contains("viewModel.dismissClipboardDetection()"))
        #expect(historySource.contains("Dismiss clipboard save prompt"))
        #expect(historySource.contains(".task"))
        #expect(historySource.contains("viewModel.checkForNewClipboardContent()"))
        #expect(historySource.contains("forcePendingClipboardCardPreviewIfRequested"))
        #expect(historySource.contains("Saves the current iPhone clipboard to SaneClip history"))
        #expect(importSource.contains("pendingClipboardChangeCount"))
        #expect(importSource.contains("pendingClipboardItemCount = max(1, pasteboard.numberOfItems)"))
        #expect(importSource.contains("pasteboard.hasStrings || pasteboard.hasURLs || pasteboard.hasImages"))
        #expect(importSource.contains("LaunchOptions.forcePendingClipboardCardPreview"))
        #expect(importSource.contains("iCloud Sync stays automatic"))
        #expect(importSource.contains("Tap only to save the current iPhone clipboard"))
    }

    @Test("iPhone onboarding describes companion scope instead of Mac Pro feature parity")
    func iPhoneOnboardingMatchesCompanionScope() throws {
        let repoRoot = projectRootURL()
        let onboardingSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(onboardingSource.contains("SaneClip Companion"))
        #expect(onboardingSource.contains("Mac is the full app"))
        #expect(onboardingSource.contains("iPhone is the companion"))
        #expect(onboardingSource.contains("iOS only exposes the current pasteboard"))
        #expect(onboardingSource.contains("Use the Share sheet"))
        #expect(!onboardingSource.contains("Choose Your Plan"))
        #expect(!onboardingSource.contains("Paste Stack + Snippets"))
        #expect(!onboardingSource.contains("Clipboard Rules + Item Notes"))
    }

    @Test("iPhone clipboard import saves every current pasteboard item")
    func iPhoneClipboardImportSavesEveryCurrentPasteboardItem() throws {
        let repoRoot = projectRootURL()
        let importSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel+ClipboardImport.swift"),
            encoding: .utf8
        )

        #expect(importSource.contains("let itemDictionaries = pasteboard.items"))
        #expect(importSource.contains("for itemDictionary in itemDictionaries"))
        #expect(importSource.contains("for item in importedItems.reversed()"))
        #expect(importSource.contains("Set<String>()"))
        #expect(importSource.contains("Set<Data>()"))
        #expect(importSource.contains("pasteboard.strings ?? []"))
        #expect(importSource.contains("pasteboard.urls ?? []"))
        #expect(importSource.contains("pasteboard.images ?? []"))
        #expect(!importSource.contains("if items.isEmpty"))
        #expect(importSource.contains("lastPasteboardChangeCount = pasteboard.changeCount"))
        #expect(importSource.contains("markCurrentPasteboardChangeHandled()"))
        #expect(importSource.contains("Task.sleep(for: .milliseconds(50))"))
    }

    @Test("Companion and automation sources preserve privacy and paste-stack state")
    func companionAndAutomationSourcesPreservePrivacyAndPasteStackState() throws {
        let repoRoot = projectRootURL()
        let importSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel+ClipboardImport.swift"),
            encoding: .utf8
        )
        let shareSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOSShareExtension/ShareViewController.swift"),
            encoding: .utf8
        )
        let projectSource = try String(
            contentsOf: repoRoot.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        let clipboardManagerSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )
        let viewModelSource = try String(
            contentsOf: repoRoot.appendingPathComponent("iOS/Views/ClipboardHistoryViewModel.swift"),
            encoding: .utf8
        )
        let urlSchemeSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Core/URLScheme/URLSchemeHandler.swift"),
            encoding: .utf8
        )

        #expect(importSource.contains("containsHighRiskSensitiveData"))
        #expect(shareSource.contains("containsHighRiskSensitiveData"))
        #expect(shareSource.contains("group.notify(queue: .main, execute: completion)"))
        #expect(shareSource.contains("UTType.image.identifier"))
        #expect(shareSource.contains("addImageToHistory"))
        #expect(projectSource.contains("NSExtensionActivationSupportsImageWithMaxCount: 1"))
        #expect(clipboardManagerSource.contains("let item = pasteStack[index]"))
        #expect(clipboardManagerSource.contains("guard didWrite else { return }"))
        #expect(clipboardManagerSource.contains("pasteStack.remove(at: currentIndex)"))
        #expect(clipboardManagerSource.contains("queueItemUpdateForSync(updatedItem)"))
        #expect(clipboardManagerSource.contains("queueDeletesForSync(removedIDs)"))
        #expect(viewModelSource.contains("SyncCoordinator.shared.queueDeleteForSync(itemID: item.id)"))
        #expect(urlSchemeSource.contains("markSelfWriteCompleted(changeCount: pasteboard.changeCount)"))
        #expect(!urlSchemeSource.contains("isSelfWrite = true"))
    }

    @Test("Public docs do not advertise hidden webhook UI")
    func publicDocsDoNotAdvertiseHiddenWebhookUI() throws {
        let repoRoot = projectRootURL()
        let checkedPaths = [
            "README.md",
            "PRIVACY.md",
            "docs/privacy.html",
            "docs/guides.html",
            "docs/how-to-automate-clipboard-webhooks-mac.html"
        ]

        for path in checkedPaths {
            let source = try String(contentsOf: repoRoot.appendingPathComponent(path), encoding: .utf8)
            #expect(!source.contains("Configure an HTTPS endpoint in Settings"))
            #expect(!source.contains("Webhooks are <strong>disabled by default</strong>"))
            #expect(!source.contains("Optional webhooks"))
            #expect(!source.contains("HMAC-signed HTTP requests"))
        }
    }

    @Test("Sync uploads do not hard-code iOS plaintext CloudKit records")
    func syncUploadsDoNotHardCodeIOSPlaintextCloudKitRecords() throws {
        let repoRoot = projectRootURL()
        let syncSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Core/Sync/SyncCoordinator.swift"),
            encoding: .utf8
        )

        #expect(syncSource.contains("shouldEncryptSyncedContent"))
        #expect(syncSource.contains("encryptHistoryKey"))
        #expect(syncSource.contains("SyncDataModel.encode(item, encrypt: Self.shouldEncryptSyncedContent"))
        #expect(!syncSource.contains("SettingsModel.shared.encryptHistory"))
        #expect(!syncSource.contains("SyncDataModel.encode(item, encrypt: false)"))
    }

    #if ENABLE_SYNC
        @Test("Sync encryption decision uses shared preference without macOS-only settings")
        func syncEncryptionDecisionUsesSharedPreference() throws {
            let suiteName = "com.saneclip.tests.sync-encryption.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer {
                defaults.removePersistentDomain(forName: suiteName)
            }

            #expect(!SyncCoordinator.shouldEncryptSyncedContent(defaults: defaults))

            defaults.set(true, forKey: SyncCoordinator.encryptHistoryKey)
            #expect(SyncCoordinator.shouldEncryptSyncedContent(defaults: defaults))

            defaults.set(false, forKey: SyncCoordinator.encryptHistoryKey)
            #expect(!SyncCoordinator.shouldEncryptSyncedContent(defaults: defaults))
        }
    #endif

    @Test("Sandboxed builds allow user-selected file access for open and save panels")
    func sandboxedBuildsGrantUserSelectedFileAccess() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        for relativePath in ["SaneClip/SaneClip.entitlements", "SaneClip/SaneClipAppStore.entitlements"] {
            let entitlementsURL = repoRoot.appendingPathComponent(relativePath)
            let entitlementsData = try Data(contentsOf: entitlementsURL)
            let entitlements = try #require(
                PropertyListSerialization.propertyList(from: entitlementsData, format: nil) as? [String: Any]
            )

            #expect(entitlements["com.apple.security.files.user-selected.read-write"] as? Bool == true)
        }
    }

    @Test("ClipboardManager free tier history limit is capped at 50")
    func clipboardManagerFreeTierHistoryLimit() {
        #expect(ClipboardManager.historyLimit(maxHistorySize: 500, isPro: false) == 50)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 50, isPro: false) == 50)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 12, isPro: false) == 12)
    }

    @Test("ClipboardManager pro tier history limit respects configured max")
    func clipboardManagerProTierHistoryLimit() {
        #expect(ClipboardManager.historyLimit(maxHistorySize: 500, isPro: true) == 500)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 50, isPro: true) == 50)
    }

    @Test("ClipboardManager unlimited history sentinel is stable")
    func clipboardManagerUnlimitedHistoryLimit() {
        #expect(ClipboardManager.usesUnlimitedHistory(maxHistorySize: 0, isPro: true))
        #expect(ClipboardManager.historyLimit(maxHistorySize: 0, isPro: true) == .max)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 0, isPro: false) == 50)
    }

    @Test("SettingsModel formats unlimited history labels clearly")
    func settingsModelHistoryLabels() {
        #expect(SettingsModel.historySizeLabel(0) == "Unlimited")
        #expect(SettingsModel.historySizeLabel(5000) == "5000")
    }

    @Test("Smart clear protects curated items")
    @MainActor
    func clipboardManagerSmartClearProtectsCuratedItems() {
        withClipboardManagerState { manager in
            let disposable = ClipboardItem(content: .text("temporary build number"), sourceAppName: "Xcode")
            let tagged = ClipboardItem(content: .text("release checklist"), sourceAppName: "Notes", tags: ["release"])
            let noted = ClipboardItem(content: .text("customer quote"), sourceAppName: "Messages", note: "Use for launch copy")
            let collected = ClipboardItem(content: .text("support draft"), sourceAppName: "Safari", collection: "Support")
            let pinned = ClipboardItem(content: .text("Pinned reference"), sourceAppName: "Mail")

            manager.history = [disposable, tagged, noted, collected, pinned]
            manager.pinnedItems = [pinned]
            manager.pasteStack = [disposable, pinned]

            let plan = manager.smartClearPlan()
            #expect(plan.removableCount == 1)
            #expect(plan.protectedCount == 4)

            _ = manager.clearSmartHistory()

            #expect(Set(manager.history.map(\.id)) == Set([tagged.id, noted.id, collected.id, pinned.id]))
            #expect(Set(manager.pasteStack.map(\.id)) == Set([pinned.id]))
            #expect(manager.pinnedItems.map(\.id) == [pinned.id])
        }
    }

    @Test("Smart clear only removes disposable items inside the selected scope")
    @MainActor
    func clipboardManagerSmartClearRespectsScope() {
        withClipboardManagerState { manager in
            let visibleDisposable = ClipboardItem(content: .text("clear me"), sourceAppName: "Xcode")
            let hiddenDisposable = ClipboardItem(content: .text("leave me"), sourceAppName: "Safari")
            let visibleProtected = ClipboardItem(
                content: .text("keep tagged note"),
                sourceAppName: "Notes",
                tags: ["keep"]
            )

            manager.history = [visibleDisposable, hiddenDisposable, visibleProtected]

            let scope = Set([visibleDisposable.id, visibleProtected.id])
            let plan = manager.clearSmartHistory(matching: scope)

            #expect(plan.matchedCount == 2)
            #expect(plan.removableCount == 1)
            #expect(plan.protectedCount == 1)
            #expect(Set(manager.history.map(\.id)) == Set([hiddenDisposable.id, visibleProtected.id]))
        }
    }

    @Test("Clear history preserves pinned items in durable history")
    @MainActor
    func clipboardManagerClearHistoryPreservesPinnedItems() {
        withClipboardManagerState { manager in
            let regular = ClipboardItem(content: .text("ephemeral"), sourceAppName: "Safari")
            let pinned = ClipboardItem(content: .text("keep me"), sourceAppName: "Notes")

            manager.history = [regular, pinned]
            manager.pinnedItems = [pinned]
            manager.pasteStack = [regular, pinned]

            _ = manager.clearHistory()

            #expect(manager.history.map(\.id) == [pinned.id])
            #expect(manager.pinnedItems.map(\.id) == [pinned.id])
            #expect(manager.pasteStack.isEmpty)
        }
    }

    @Test("ClipboardManager batch edit updates all item mirrors with one call")
    @MainActor
    func clipboardManagerBatchEditUpdatesMirrors() {
        withClipboardManagerState { manager in
            let item = ClipboardItem(content: .text("before"), sourceAppName: "Notes")

            manager.history = [item]
            manager.pinnedItems = [item]
            manager.pasteStack = [item]

            manager.updateItem(
                id: item.id,
                newContent: "after",
                title: item.title,
                tags: item.tags,
                collection: item.collection,
                note: item.note,
                updateMetadata: false
            )

            guard case let .text(historyText) = manager.history[0].content else {
                Issue.record("Expected history item to remain text")
                return
            }
            guard case let .text(pinnedText) = manager.pinnedItems[0].content else {
                Issue.record("Expected pinned item to remain text")
                return
            }
            guard case let .text(stackText) = manager.pasteStack[0].content else {
                Issue.record("Expected paste stack item to remain text")
                return
            }

            #expect(historyText == "after")
            #expect(pinnedText == "after")
            #expect(stackText == "after")
        }
    }

    @Test("Edit sheet saves item changes through the batch update path")
    func editSheetUsesBatchUpdatePath() throws {
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )

        guard let helperStart = rowSource.range(of: "private func saveEditSheet()"),
              let helperEnd = rowSource.range(of: "    // MARK: - Accessibility")
        else {
            Issue.record("Could not find saveEditSheet helper source")
            return
        }

        let saveEditSheetSource = String(rowSource[helperStart.lowerBound ..< helperEnd.lowerBound])
        #expect(saveEditSheetSource.contains("clipboardManager.updateItem("))
        #expect(rowSource.contains("onSave: saveEditSheet"))
        #expect(!saveEditSheetSource.contains("updateItemContent("))
        #expect(!saveEditSheetSource.contains("updateItemTitle("))
        #expect(!saveEditSheetSource.contains("updateItemTags("))
        #expect(!saveEditSheetSource.contains("updateItemCollection("))
        #expect(!saveEditSheetSource.contains("updateItemNote("))
    }

    @Test("Snippet intents require Pro")
    @MainActor
    func snippetIntentsRequirePro() async {
        let previousManager = ClipboardManager.shared
        let basicManager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        basicManager.licenseService = nil
        ClipboardManager.shared = basicManager
        defer {
            ClipboardManager.shared = previousManager
        }

        let listIntent = ListSnippetsIntent()
        do {
            _ = try await listIntent.perform()
            #expect(Bool(false))
        } catch IntentError.proFeatureRequiresPro {
            #expect(true)
        } catch {
            #expect(Bool(false))
        }

        let pasteIntent = PasteSnippetIntent()
        pasteIntent.snippetName = "any"
        do {
            _ = try await pasteIntent.perform()
            #expect(Bool(false))
        } catch IntentError.proFeatureRequiresPro {
            #expect(true)
        } catch {
            #expect(Bool(false))
        }
    }

    @Test("SettingsModel excludes apps correctly")
    @MainActor
    func settingsModelExcludedApps() {
        let settings = SettingsModel.shared

        // Save original state
        let originalExcluded = settings.excludedApps

        // Test excluding an app
        settings.excludedApps = ["com.test.app"]
        #expect(settings.isAppExcluded("com.test.app") == true)
        #expect(settings.isAppExcluded("com.other.app") == false)
        #expect(settings.isAppExcluded(nil) == false)

        // Restore original state
        settings.excludedApps = originalExcluded
    }

    @Test("SettingsModel round-trips open-history-at-cursor preference")
    @MainActor
    func settingsModelOpenHistoryAtCursorRoundTrip() throws {
        let settings = SettingsModel.shared
        let original = settings.openHistoryAtCursor
        defer { settings.openHistoryAtCursor = original }

        let payload: [String: Any] = [
            "version": 1,
            "openHistoryAtCursor": true
        ]
        let exported = try JSONSerialization.data(withJSONObject: payload)

        settings.openHistoryAtCursor = false
        try settings.importSettings(from: exported)

        #expect(settings.openHistoryAtCursor == true)
    }

    @Test("SettingsModel round-trips menu bar visibility preference")
    @MainActor
    func settingsModelMenuBarVisibilityRoundTrip() throws {
        let settings = SettingsModel.shared
        let original = settings.showMenuBarIcon
        let originalDock = settings.showInDock
        defer {
            settings.showMenuBarIcon = original
            settings.showInDock = originalDock
        }

        let payload: [String: Any] = [
            "version": 1,
            "showMenuBarIcon": false
        ]
        settings.showInDock = true
        settings.showMenuBarIcon = true
        try settings.importSettings(from: JSONSerialization.data(withJSONObject: payload))

        #expect(settings.showMenuBarIcon == false)
        #expect(settings.showInDock == true)

        let exported = try #require(
            try JSONSerialization.jsonObject(with: settings.exportSettings()) as? [String: Any]
        )
        #expect(exported["showMenuBarIcon"] as? Bool == false)
    }

    @Test("SettingsModel prevents hiding both Dock and menu bar entry points")
    @MainActor
    func settingsModelKeepsAtLeastOneAppEntryPoint() {
        let settings = SettingsModel.shared
        let originalMenu = settings.showMenuBarIcon
        let originalDock = settings.showInDock
        defer {
            settings.showMenuBarIcon = originalMenu
            settings.showInDock = originalDock
        }

        settings.showInDock = false
        settings.showMenuBarIcon = false
        #expect(settings.showInDock == true)
        #expect(settings.showMenuBarIcon == false)

        settings.showInDock = false
        #expect(settings.showInDock == false)
        #expect(settings.showMenuBarIcon == true)
    }

    @Test("SettingsModel launch recovery keeps Dock visible when menu icon is hidden")
    @MainActor
    func settingsModelLaunchRecoveryKeepsDockVisible() {
        let defaults = ClipPreferences.current
        let originalMenu = defaults.object(forKey: "showMenuBarIcon")
        let originalDock = defaults.object(forKey: "showInDock")
        defer {
            if let originalMenu {
                defaults.set(originalMenu, forKey: "showMenuBarIcon")
            } else {
                defaults.removeObject(forKey: "showMenuBarIcon")
            }
            if let originalDock {
                defaults.set(originalDock, forKey: "showInDock")
            } else {
                defaults.removeObject(forKey: "showInDock")
            }
        }

        defaults.set(false, forKey: "showMenuBarIcon")
        defaults.set(false, forKey: "showInDock")

        let settings = SettingsModel()

        #expect(settings.showMenuBarIcon == false)
        #expect(settings.showInDock == true)
        #expect(defaults.bool(forKey: "showInDock") == true)
    }

    @Test("SettingsModel round-trips capture OCR settings")
    @MainActor
    func settingsModelCaptureOCRRoundTrip() throws {
        let settings = SettingsModel.shared
        let originalAutoOCR = settings.autoOCRCapturedScreenshots
        let originalLanguage = settings.captureOCRLanguage
        defer {
            settings.autoOCRCapturedScreenshots = originalAutoOCR
            settings.captureOCRLanguage = originalLanguage
        }

        let payload: [String: Any] = [
            "version": 1,
            "autoOCRCapturedScreenshots": false,
            "captureOCRLanguage": CaptureOCRLanguage.spanish.rawValue
        ]
        settings.autoOCRCapturedScreenshots = true
        settings.captureOCRLanguage = .automatic
        try settings.importSettings(from: JSONSerialization.data(withJSONObject: payload))

        #expect(settings.autoOCRCapturedScreenshots == false)
        #expect(settings.captureOCRLanguage == .spanish)

        let exported = try #require(
            try JSONSerialization.jsonObject(with: settings.exportSettings()) as? [String: Any]
        )
        #expect(exported["autoOCRCapturedScreenshots"] as? Bool == false)
        #expect(exported["captureOCRLanguage"] as? String == CaptureOCRLanguage.spanish.rawValue)

        let legacyPayload: [String: Any] = [
            "captureOCRLanguage": CaptureOCRLanguage.englishUS.displayName
        ]
        try settings.importSettings(from: JSONSerialization.data(withJSONObject: legacyPayload))
        #expect(settings.captureOCRLanguage == .englishUS)
    }

    @Test("SettingsModel keeps Dock hidden by default")
    func settingsModelDockDefaultIsHidden() {
        #expect(SettingsModel.defaultShowInDock == false)
    }

    @Test("Dock visibility uses SaneActivationPolicy so XCTest hosts cannot leave ghost Dock tiles")
    func dockVisibilityRoutesThroughSharedActivationPolicy() throws {
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/SettingsModel.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let settingsWindowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/SettingsWindowController.swift"),
            encoding: .utf8
        )
        let updateSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Services/UpdateService.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("SaneActivationPolicy.applyPolicy(showDockIcon: showInDock)"))
        #expect(!settingsSource.contains("NSApp.setActivationPolicy(showInDock ? .regular : .accessory)"))
        #expect(appSource.contains("SaneActivationPolicy.applyInitialPolicy(showDockIcon: SettingsModel.shared.showInDock)"))
        #expect(settingsWindowSource.contains("SaneActivationPolicy.restorePolicy(showDockIcon: SettingsModel.shared.showInDock)"))
        #expect(updateSource.contains("SaneActivationPolicy.restorePolicy(showDockIcon: SettingsModel.shared.showInDock)"))
    }

    @Test("Clipboard history export imports through the same JSON model")
    @MainActor
    func clipboardHistoryExportImportRoundTrip() throws {
        let source = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        let original = ClipboardItem(
            id: UUID(),
            content: .text("Export/import regression clip"),
            timestamp: Date(timeIntervalSince1970: 1_779_206_129),
            sourceAppBundleID: "com.apple.TextEdit",
            sourceAppName: "TextEdit",
            pasteCount: 3,
            title: "Round Trip",
            tags: ["backup"],
            collection: "QA",
            note: "Must import after export",
            ocrText: "searchable text"
        )
        source.history = [original]

        let data = try #require(source.exportHistory())
        let decoded = try JSONDecoder().decode([SavedClipboardItem].self, from: data)
        #expect(decoded.map(\.text) == ["Export/import regression clip"])

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-history-\(UUID().uuidString).json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: storage) }
        let target = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: true, storageDirectory: storage)
        let importedCount = try target.importHistory(from: url, merge: false)

        #expect(importedCount == 1)
        let imported = try #require(target.history.first)
        guard case let .text(importedText) = imported.content else {
            Issue.record("Expected imported item to be text")
            return
        }
        #expect(importedText == "Export/import regression clip")
        #expect(imported.title == "Round Trip")
        #expect(imported.tags == ["backup"])
        #expect(imported.collection == "QA")
        #expect(imported.note == "Must import after export")
        #expect(imported.ocrText == "searchable text")
    }

    @Test("SettingsModel normalizes unsupported capture size values")
    func settingsModelNormalizesCaptureSizes() {
        #expect(SettingsModel.normalizedCaptureTextBytes(64 * 1024) == 64 * 1024)
        #expect(SettingsModel.normalizedCaptureTextBytes(123_456) == 256 * 1024)

        #expect(SettingsModel.normalizedCaptureImageBytes(10 * 1024 * 1024) == 10 * 1024 * 1024)
        #expect(SettingsModel.normalizedCaptureImageBytes(7_654_321) == 5 * 1024 * 1024)
    }

    @Test("URL tracking parameters are stripped")
    func urlTrackingParamsStripped() {
        let urlWithTracking = "https://example.com/page?" +
            "utm_source=newsletter&utm_medium=email&real_param=keep&fbclid=abc123"
        let cleaned = ClipboardItem.stripTrackingParams(from: urlWithTracking)

        #expect(cleaned == "https://example.com/page?real_param=keep")
        #expect(!cleaned.contains("utm_"))
        #expect(!cleaned.contains("fbclid"))
    }

    @Test("Clean URL remains unchanged")
    func cleanUrlUnchanged() {
        let cleanUrl = "https://example.com/page?id=123&name=test"
        let result = ClipboardItem.stripTrackingParams(from: cleanUrl)

        #expect(result == cleanUrl)
    }

    // MARK: - Extended Text Transforms (Phase 2)

    @Test("Reverse lines reverses multi-line text")
    func testReverseLines() {
        let input = "Line 1\nLine 2\nLine 3"
        let result = TextTransform.reverseLines.apply(to: input)

        #expect(result == "Line 3\nLine 2\nLine 1")
    }

    @Test("JSON pretty print formats valid JSON")
    func testJsonPrettyPrint() {
        let input = #"{"name":"John","age":30}"#
        let result = TextTransform.jsonPrettyPrint.apply(to: input)

        #expect(result.contains("  ")) // Has indentation
        #expect(result.contains("\n")) // Has newlines
        #expect(result.contains("\"name\""))
    }

    @Test("JSON pretty print returns original for invalid JSON")
    func jsonPrettyPrintInvalid() {
        let input = "not valid json { broken"
        let result = TextTransform.jsonPrettyPrint.apply(to: input)

        #expect(result == input) // Returns original unchanged
    }

    @Test("Strip HTML removes tags and keeps text")
    func testStripHTML() {
        let input = "<p>Hello <strong>world</strong>!</p>"
        let result = TextTransform.stripHTML.apply(to: input)

        #expect(!result.contains("<"))
        #expect(!result.contains(">"))
        #expect(result.contains("Hello"))
        #expect(result.contains("world"))
    }

    @Test("Strip Markdown removes formatting")
    func testMarkdownToPlain() {
        let input = "# Header\n**bold** and *italic* text"
        let result = TextTransform.markdownToPlain.apply(to: input)

        #expect(!result.contains("#"))
        #expect(!result.contains("**"))
        #expect(!result.contains("*"))
        #expect(result.contains("bold"))
        #expect(result.contains("italic"))
    }

    @Test("Strip Markdown handles links")
    func markdownLinksStripped() {
        let input = "Check out [this link](https://example.com) for more info"
        let result = TextTransform.markdownToPlain.apply(to: input)

        #expect(!result.contains("["))
        #expect(!result.contains("]("))
        #expect(result.contains("this link"))
    }

    // MARK: - Clipboard Rules Engine Tests (Phase 2)

    @Test("ClipboardRulesManager normalizes line endings")
    @MainActor
    func testNormalizeLineEndings() {
        let rules = ClipboardRulesManager.shared

        // Save original state
        let originalValue = rules.normalizeLineEndings

        // Enable rule
        rules.normalizeLineEndings = true

        // Disable other rules to isolate test
        let originalTrim = rules.autoTrimWhitespace
        let originalSpaces = rules.removeDuplicateSpaces
        let originalLowercase = rules.lowercaseURLs
        let originalTracking = rules.stripTrackingParams

        rules.autoTrimWhitespace = false
        rules.removeDuplicateSpaces = false
        rules.lowercaseURLs = false
        rules.stripTrackingParams = false

        let input = "Line 1\r\nLine 2\rLine 3\nLine 4"
        let result = rules.process(input)

        #expect(!result.contains("\r"))
        #expect(result == "Line 1\nLine 2\nLine 3\nLine 4")

        // Restore original state
        rules.normalizeLineEndings = originalValue
        rules.autoTrimWhitespace = originalTrim
        rules.removeDuplicateSpaces = originalSpaces
        rules.lowercaseURLs = originalLowercase
        rules.stripTrackingParams = originalTracking
    }

    @Test("ClipboardRulesManager removes duplicate spaces")
    @MainActor
    func testRemoveDuplicateSpaces() {
        let rules = ClipboardRulesManager.shared

        // Save original state
        let originalSpaces = rules.removeDuplicateSpaces
        let originalTrim = rules.autoTrimWhitespace
        let originalTracking = rules.stripTrackingParams
        let originalLineEndings = rules.normalizeLineEndings
        let originalLowercase = rules.lowercaseURLs

        // Configure for isolated test
        rules.removeDuplicateSpaces = true
        rules.autoTrimWhitespace = false
        rules.stripTrackingParams = false
        rules.normalizeLineEndings = false
        rules.lowercaseURLs = false

        let input = "Hello    world  test"
        let result = rules.process(input)

        #expect(result == "Hello world test")

        // Restore
        rules.removeDuplicateSpaces = originalSpaces
        rules.autoTrimWhitespace = originalTrim
        rules.stripTrackingParams = originalTracking
        rules.normalizeLineEndings = originalLineEndings
        rules.lowercaseURLs = originalLowercase
    }

    // MARK: - Sensitive Data Detection Tests (Phase 3)

    @Test("Detects valid credit card numbers with Luhn validation")
    func creditCardDetection() {
        let detector = SensitiveDataDetector.shared

        // Valid Visa test number
        let validCard = "4111 1111 1111 1111"
        let detected = detector.detect(in: validCard)
        #expect(detected.contains(.creditCard))

        // Invalid number (fails Luhn)
        let invalidCard = "4111 1111 1111 1112"
        let notDetected = detector.detect(in: invalidCard)
        #expect(!notDetected.contains(.creditCard))
    }

    @Test("Detects SSN patterns")
    func sSNDetection() {
        let detector = SensitiveDataDetector.shared

        // Standard format with dashes
        let ssn = "My SSN is 123-45-6789"
        let detected = detector.detect(in: ssn)
        #expect(detected.contains(.ssn))

        // Plain numbers need context
        let plainSSN = "SSN: 123456789"
        let plainDetected = detector.detect(in: plainSSN)
        #expect(plainDetected.contains(.ssn))
    }

    @Test("Detects common API key patterns")
    func aPIKeyDetection() {
        let detector = SensitiveDataDetector.shared

        // OpenAI key pattern
        let openAI = "sk-abc123def456ghi789jkl012mno345pqr678"
        #expect(detector.detect(in: openAI).contains(.apiKey))

        // GitHub PAT pattern
        let github = "ghp_abcdefghijklmnopqrstuvwxyz1234567890"
        #expect(detector.detect(in: github).contains(.apiKey))

        // AWS Access Key ID
        let aws = "AKIAIOSFODNN7EXAMPLE"
        #expect(detector.detect(in: aws).contains(.apiKey))
    }

    @Test("Detects password patterns")
    func passwordDetection() {
        let detector = SensitiveDataDetector.shared

        let passwordAssignment = "password: mySecretPass123"
        #expect(detector.detect(in: passwordAssignment).contains(.password))

        let pwdEquals = "pwd=supersecret"
        #expect(detector.detect(in: pwdEquals).contains(.password))

        let generatedBrowserExtensionPassword = "F9x!q2Lm#7"
        #expect(detector.detect(in: generatedBrowserExtensionPassword).contains(.password))
    }

    @Test("Standalone generated password detection avoids common text false positives")
    @MainActor
    func standaloneGeneratedPasswordDetectionAvoidsCommonFalsePositives() {
        let detector = SensitiveDataDetector.shared

        #expect(!detector.detect(in: "https://example.com/Login?token=Abc123!").contains(.password))
        #expect(!detector.detect(in: "person+tag@example.com").contains(.password))
        #expect(!detector.detect(in: "Release 2026 is ready!").contains(.password))
        #expect(ClipboardManager.shouldSkipSensitiveTextCapture("F9x!q2Lm#7"))
        #expect(!ClipboardManager.shouldSkipSensitiveTextCapture("Release 2026 is ready!"))
    }

    @Test("Password manager bundle IDs match built-in exclusion claims")
    func passwordManagerBundleIDsMatchBuiltInExclusionClaims() {
        let bundleIDs = ClipboardManager.knownPasswordManagerBundleIDs

        #expect(bundleIDs.contains("com.1password.1password"))
        #expect(bundleIDs.contains("com.bitwarden.desktop"))
        #expect(bundleIDs.contains("com.lastpass.lastpass"))
        #expect(bundleIDs.contains("com.dashlane.dashlane"))
        #expect(bundleIDs.contains("org.keepassxc.keepassxc"))
    }

    @Test("Detects private key blocks")
    func privateKeyDetection() {
        let detector = SensitiveDataDetector.shared

        let rsaKey = [
            "-----BEGIN RSA", "PRIVATE KEY-----",
            "MIIEowIBAAKCAQEA...",
            "-----END RSA", "PRIVATE KEY-----"
        ].joined(separator: " ")
        #expect(detector.detect(in: rsaKey).contains(.privateKey))

        let sshKey = ["-----BEGIN OPENSSH", "PRIVATE KEY-----"].joined(separator: " ")
        #expect(detector.detect(in: sshKey).contains(.privateKey))
    }

    @Test("Detects email addresses")
    func emailDetection() {
        let detector = SensitiveDataDetector.shared

        let email = "Contact me at john.doe@example.com for more info"
        #expect(detector.detect(in: email).contains(.email))
    }

    @Test("High-risk sensitive filter allows ordinary emails but blocks secrets")
    func highRiskSensitiveFilterExcludesEmailOnlyText() {
        let detector = SensitiveDataDetector.shared

        #expect(!detector.containsHighRiskSensitiveData(in: "Contact john.doe@example.com"))
        #expect(detector.containsHighRiskSensitiveData(in: "password: CorrectHorseBatteryStaple!"))
    }

    @Test("No false positives on normal text")
    func noFalsePositives() {
        let detector = SensitiveDataDetector.shared

        let normalText = "Hello, this is a normal message with no sensitive data."
        #expect(detector.detect(in: normalText).isEmpty)

        let shortNumbers = "My phone is 555-1234"
        #expect(!detector.detect(in: shortNumbers).contains(.creditCard))
    }

    @Test("SyncCoordinator maps not-authenticated errors to no-account status")
    func syncCoordinatorNotAuthenticatedStatus() {
        #expect(SyncCoordinator.status(for: .notAuthenticated) == .noAccount)
    }

    @Test("SyncCoordinator maps other CloudKit errors to generic error status")
    func syncCoordinatorGenericErrorStatus() {
        #expect(SyncCoordinator.status(for: .networkUnavailable) == .error)
    }

    @Test("SyncCoordinator failure diagnostics include CloudKit domain and code")
    func syncCoordinatorFailureDiagnostic() {
        let error = CKError(.networkUnavailable)
        let diagnostic = SyncCoordinator.failureDiagnostic(message: "Manual sync failed", error: error)

        #expect(diagnostic.contains("Manual sync failed"))
        #expect(diagnostic.contains("CKErrorDomain"))
        #expect(diagnostic.contains("code=3"))
        #expect(diagnostic.contains("status=Error"))
    }

    @Test("SharedClipboardItem text round-trips through stored iOS persistence")
    func sharedClipboardItemStoredTextRoundTrip() throws {
        let item = try SharedClipboardItem(
            id: #require(UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")),
            content: .text("This is a long piece of text that should stay intact across relaunches."),
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            sourceAppBundleID: "com.apple.MobileSMS",
            sourceAppName: "Messages",
            pasteCount: 2,
            note: "keep this",
            deviceId: "ios-device",
            deviceName: "iPhone"
        )

        let stored = item.storedItem
        let restored = try #require(SharedClipboardItem(storedItem: stored))

        #expect(restored.fullText == item.fullText)
        #expect(restored.note == "keep this")
        #expect(restored.sourceAppName == "Messages")
    }

    @Test("SharedClipboardItem image round-trips through stored iOS persistence")
    func sharedClipboardItemStoredImageRoundTrip() throws {
        let data = Data([0x00, 0x01, 0x02, 0x03])
        let item = SharedClipboardItem(
            content: .imageData(data, width: 32, height: 18),
            deviceId: "ios-device",
            deviceName: "iPhone"
        )

        let stored = item.storedItem
        let restored = try #require(SharedClipboardItem(storedItem: stored))

        guard case let .imageData(restoredData, width, height) = restored.content else {
            Issue.record("Expected restored image content")
            return
        }

        #expect(restoredData == data)
        #expect(width == 32)
        #expect(height == 18)
    }

    @Test("SyncCoordinator seeds existing history records when sync starts fresh")
    func syncCoordinatorInitialRecordSeeding() throws {
        let first = try #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        let second = try #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222"))

        let recordNames = SyncCoordinator.initialRecordNamesToSeed(
            historyIDs: [first, second],
            pendingRecordNames: Set<String>()
        )

        #expect(recordNames == [first.uuidString, second.uuidString])
    }

    @Test("SyncCoordinator defers initial local seed until the zone bootstrap completes")
    func syncCoordinatorDefersInitialSeedUntilZoneBootstrap() {
        #expect(
            SyncCoordinator.shouldQueueInitialLocalSeedAfterZoneBootstrap(
                previousStateExists: false,
                savedZoneCount: 1
            )
        )
        #expect(
            !SyncCoordinator.shouldQueueInitialLocalSeedAfterZoneBootstrap(
                previousStateExists: true,
                savedZoneCount: 1
            )
        )
        #expect(
            !SyncCoordinator.shouldQueueInitialLocalSeedAfterZoneBootstrap(
                previousStateExists: false,
                savedZoneCount: 0
            )
        )
    }

    @Test("SyncCoordinator resets stale iPhone sync state when upgrading from pre-2.2.6")
    func syncCoordinatorResetsStaleIOSBootstrapStateOnUpgrade() {
        #expect(
            SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: true,
                lastRunAppVersion: "2.1",
                currentAppVersion: "2.2.6"
            )
        )
        #expect(
            SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: true,
                lastRunAppVersion: nil,
                currentAppVersion: "2.2.8"
            )
        )
        #expect(
            !SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: false,
                lastRunAppVersion: "2.1",
                currentAppVersion: "2.2.6"
            )
        )
        #expect(
            !SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: true,
                lastRunAppVersion: "2.2.6",
                currentAppVersion: "2.2.6"
            )
        )
        #expect(
            !SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: true,
                lastRunAppVersion: "2.2.8",
                currentAppVersion: "2.2.8"
            )
        )
        #expect(
            !SyncCoordinator.shouldResetStaleIOSBootstrapState(
                previousStateExists: true,
                lastRunAppVersion: "2.1",
                currentAppVersion: "2.2.5"
            )
        )
    }

    @Test("SyncCoordinator offers manual reset when sync state or diagnostics exist")
    func syncCoordinatorOffersManualReset() {
        #expect(
            SyncCoordinator.shouldOfferManualReset(
                isSyncEnabled: true,
                lastSyncDate: nil,
                connectedDeviceCount: 0,
                hasPersistedState: false
            )
        )
        #expect(
            SyncCoordinator.shouldOfferManualReset(
                isSyncEnabled: false,
                lastSyncDate: Date(timeIntervalSince1970: 1),
                connectedDeviceCount: 0,
                hasPersistedState: false
            )
        )
        #expect(
            SyncCoordinator.shouldOfferManualReset(
                isSyncEnabled: false,
                lastSyncDate: nil,
                connectedDeviceCount: 2,
                hasPersistedState: false
            )
        )
        #expect(
            SyncCoordinator.shouldOfferManualReset(
                isSyncEnabled: false,
                lastSyncDate: nil,
                connectedDeviceCount: 0,
                hasPersistedState: true
            )
        )
        #expect(
            !SyncCoordinator.shouldOfferManualReset(
                isSyncEnabled: false,
                lastSyncDate: nil,
                connectedDeviceCount: 0,
                hasPersistedState: false
            )
        )
    }

    @Test("SyncCoordinator restart decision preserves current sync toggle")
    func syncCoordinatorRestartDecisionAfterManualReset() {
        #expect(SyncCoordinator.shouldRestartSyncAfterManualReset(isSyncEnabled: true))
        #expect(!SyncCoordinator.shouldRestartSyncAfterManualReset(isSyncEnabled: false))
    }

    @Test("SyncCoordinator relies on CKSyncEngine automatic send after bootstrap seeding")
    func syncCoordinatorUsesAutomaticSendAfterBootstrapSeed() {
        #expect(
            SyncCoordinator.postBootstrapSeedFollowUp(seededRecordCount: 2) == .waitForAutomaticSend
        )
        #expect(
            SyncCoordinator.postBootstrapSeedFollowUp(seededRecordCount: 0) == .none
        )
    }

    @Test("SyncCoordinator does not re-seed already pending history records")
    func syncCoordinatorSkipsPendingRecordSeeds() throws {
        let first = try #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
        let second = try #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222"))

        let recordNames = SyncCoordinator.initialRecordNamesToSeed(
            historyIDs: [first, second],
            pendingRecordNames: [first.uuidString]
        )

        #expect(recordNames == [second.uuidString])
    }

    @Test("SyncCoordinator keeps full local items when filtering seed candidates")
    func syncCoordinatorFiltersInitialLocalSeedItems() throws {
        let first = try SharedClipboardItem(
            id: #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111")),
            content: .text("first")
        )
        let second = try SharedClipboardItem(
            id: #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222")),
            content: .text("second")
        )

        let items = SyncCoordinator.initialLocalSeedItems(
            items: [first, second],
            pendingRecordNames: [first.id.uuidString]
        )

        #expect(items.map(\.id) == [second.id])
        #expect(items.first?.fullText == "second")
    }

    @Test("During the first upload, a remote deletion keeps a waiting clip and removes one already sent")
    func syncCoordinatorRemoteDeletesDuringInitialSeed() {
        let waiting = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
        let sent = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
        func applies(_ id: CKRecord.ID, seeding: Bool) -> Bool {
            SyncCoordinator.shouldApplyRemoteDeletion(of: id, isInitialLocalSeedPending: seeding, waiting: [waiting])
        }
        #expect(!applies(waiting, seeding: true))
        #expect(applies(sent, seeding: true))
        #expect(applies(waiting, seeding: false))
    }

    @Test("Remote sync removes a deleted clip even when no new clips arrive")
    func remoteSyncRemovesDeletedClipWhenIncomingIsEmpty() throws {
        let kept = try SharedClipboardItem(
            id: #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111")),
            content: .text("kept")
        )
        let removed = try SharedClipboardItem(
            id: #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222")),
            content: .text("removed")
        )

        let merged = SyncCoordinator.mergingRemoteItems(
            history: [kept, removed],
            pinned: [removed],
            incoming: [],
            deletedIDs: [removed.id]
        )

        #expect(merged.didChange)
        #expect(merged.history.map(\.id) == [kept.id])
        #expect(merged.pinned.isEmpty)
    }

    @Test("Remote sync does not add a clip that was deleted in the same batch")
    func remoteSyncDoesNotRestoreDeletedClip() throws {
        let item = try SharedClipboardItem(
            id: #require(UUID(uuidString: "33333333-3333-3333-3333-333333333333")),
            content: .text("gone")
        )

        let merged = SyncCoordinator.mergingRemoteItems(
            history: [item],
            pinned: [],
            incoming: [item],
            deletedIDs: [item.id]
        )

        #expect(merged.history.isEmpty)
        #expect(merged.didChange)
    }

    @Test("Only clips marked at save time are queued again")
    func pendingUploadQueueSkipsOldAndUploadedClips() throws {
        let pendingID = try #require(UUID(uuidString: "44444444-4444-4444-4444-444444444444"))
        let oldID = try #require(UUID(uuidString: "55555555-5555-5555-5555-555555555555"))
        let uploadedID = try #require(UUID(uuidString: "66666666-6666-6666-6666-666666666666"))

        #expect(SyncCoordinator.shouldQueuePendingUpload(
            itemID: pendingID,
            pendingIDs: [pendingID, uploadedID],
            uploadedIDs: [uploadedID]
        ))
        #expect(!SyncCoordinator.shouldQueuePendingUpload(
            itemID: oldID,
            pendingIDs: [pendingID],
            uploadedIDs: []
        ))
        #expect(!SyncCoordinator.shouldQueuePendingUpload(
            itemID: uploadedID,
            pendingIDs: [uploadedID],
            uploadedIDs: [uploadedID]
        ))
        #expect(PendingSyncUploadIDs.adding(pendingID, to: []) == [pendingID.uuidString])
        #expect(PendingSyncUploadIDs.removing(pendingID, from: [pendingID.uuidString]).isEmpty)
    }

    @Test("Uploaded id list keeps the newest ids and drops the oldest")
    func uploadedIDListTrimsOldest() {
        let stored = SyncCoordinator.uploadedIDList(
            existing: ["a", "b", "c"],
            newID: "b",
            limit: 3
        )
        #expect(stored == ["a", "c", "b"])

        let trimmed = SyncCoordinator.uploadedIDList(
            existing: ["a", "b", "c"],
            newID: "d",
            limit: 3
        )
        #expect(trimmed == ["b", "c", "d"])
    }

    @Test("Widget timelines use sample rows only in the gallery preview")
    func widgetTimelineUsesSamplesOnlyForPreview() {
        let samples = ["sample"]
        #expect(WidgetTimelineSelection.items(
            stored: nil,
            limit: 3,
            isPreview: false,
            samples: samples
        ).isEmpty)
        #expect(WidgetTimelineSelection.items(
            stored: nil,
            limit: 3,
            isPreview: true,
            samples: samples
        ) == samples)
        #expect(WidgetTimelineSelection.items(
            stored: ["one", "two"],
            limit: 1,
            isPreview: false,
            samples: samples
        ) == ["one"])
    }

    @Test("SyncCoordinator resets state when the primary sync zone is deleted")
    func syncCoordinatorResetsForPrimaryZoneDeletion() {
        #expect(
            SyncCoordinator.shouldResetSyncState(
                forDeletedZoneIDs: [SyncDataModel.zoneID]
            )
        )
    }

    @Test("SyncCoordinator ignores unrelated zone deletions")
    func syncCoordinatorIgnoresUnrelatedZoneDeletion() {
        let otherZoneID = CKRecordZone.ID(zoneName: "other-zone", ownerName: CKCurrentUserDefaultName)
        #expect(
            !SyncCoordinator.shouldResetSyncState(
                forDeletedZoneIDs: [otherZoneID]
            )
        )
    }

    @Test("SyncCoordinator only tracks pending save record IDs")
    func syncCoordinatorPendingSaveRecordIDs() {
        let saveID = CKRecord.ID(
            recordName: "11111111-1111-1111-1111-111111111111",
            zoneID: SyncDataModel.zoneID
        )
        let deleteID = CKRecord.ID(
            recordName: "22222222-2222-2222-2222-222222222222",
            zoneID: SyncDataModel.zoneID
        )

        let pendingIDs = SyncCoordinator.pendingSaveRecordIDs(
            from: [
                .saveRecord(saveID),
                .deleteRecord(deleteID)
            ]
        )

        #expect(pendingIDs == [saveID])
    }

    @Test("SaneClip launch eagerly initializes sync once clipboard history is ready")
    func saneClipLaunchSyncBootstrapGate() {
        #expect(!SaneClipAppDelegate.shouldInitializeSyncOnLaunch(
            hasClipboardManager: false,
            syncFeatureCompiled: true
        ))
        #expect(!SaneClipAppDelegate.shouldInitializeSyncOnLaunch(
            hasClipboardManager: true,
            syncFeatureCompiled: false
        ))
        #expect(SaneClipAppDelegate.shouldInitializeSyncOnLaunch(
            hasClipboardManager: true,
            syncFeatureCompiled: true
        ))
    }

    @Test("ExcludedAppsInline reads bundle identifiers from selected app bundles")
    func excludedAppsInlineReadsBundleIDFromAppURL() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let appURL = tempRoot.appendingPathComponent("Fake.app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let plistURL = contentsURL.appendingPathComponent("Info.plist")

        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.fake",
            "CFBundleName": "Fake"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: plistURL)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        #expect(ExcludedAppsInline.selectedBundleID(fromSelectedAppURL: appURL) == "com.example.fake")
    }

    @Test("ExcludedAppsInline rejects non-app selections")
    func excludedAppsInlineRejectsNonAppSelections() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        #expect(ExcludedAppsInline.selectedBundleID(fromSelectedAppURL: tempRoot) == nil)
    }

    @Test("ExcludedAppsInline avoids duplicate bundle IDs when adding exclusions")
    func excludedAppsInlineDeduplicatesBundleIDs() {
        let updated = ExcludedAppsInline.updatedExcludedApps(
            afterAdding: "com.example.fake",
            to: ["com.example.fake"]
        )

        #expect(updated == ["com.example.fake"])
    }

    @Test("ExcludedAppsInline keyboard selection moves predictably through excluded app rows")
    func excludedAppsInlineKeyboardSelectionMovement() {
        let apps = ["com.example.one", "com.example.two", "com.example.three"]

        #expect(ExcludedAppsInline.nextExcludedAppSelection(current: nil, excludedApps: apps, direction: 1) == "com.example.one")
        #expect(ExcludedAppsInline.nextExcludedAppSelection(current: "com.example.one", excludedApps: apps, direction: 1) == "com.example.two")
        #expect(ExcludedAppsInline.nextExcludedAppSelection(current: "com.example.three", excludedApps: apps, direction: 1) == "com.example.three")
        #expect(ExcludedAppsInline.nextExcludedAppSelection(current: "com.example.two", excludedApps: apps, direction: -1) == "com.example.one")
        #expect(ExcludedAppsInline.nextExcludedAppSelection(current: "com.example.one", excludedApps: apps, direction: -1) == "com.example.one")
    }

    @Test("SettingsView command-digit mapping follows sidebar order")
    func settingsViewCommandDigitMapping() {
        var expected: [SettingsView.SettingsTab] = [.general, .clipboard, .snippets, .shortcuts, .history, .privacy]
        // The app target owns ENABLE_SYNC; the test target does not inherit it.
        if let sync = SettingsView.SettingsTab(rawValue: "Sync") { expected.append(sync) }
        expected += [.license, .about]
        #expect(SettingsView.SettingsTab.allCases == expected)
        for (index, tab) in SettingsView.SettingsTab.allCases.enumerated() {
            #expect(SettingsView.tab(forShortcutIndex: index) == tab)
        }

        #expect(SettingsView.tab(forShortcutIndex: -1) == nil)
        #expect(SettingsView.tab(forShortcutIndex: SettingsView.SettingsTab.allCases.count) == nil)
    }

    @Test("SettingsView uses shared SaneUI settings chrome")
    func settingsViewUsesSharedSaneUIChrome() throws {
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/SettingsView.swift"),
            encoding: .utf8
        )
        let generalSettingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/GeneralSettingsView.swift"),
            encoding: .utf8
        )
        let generalSettingsActionsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/GeneralSettingsView+Actions.swift"),
            encoding: .utf8
        )
        let excludedAppsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ExcludedAppsSettingsView.swift"),
            encoding: .utf8
        )
        let directSupportSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("DirectDistributionSupport.swift"),
            encoding: .utf8
        )
        let iosSettingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("iOS/Views/SettingsTab.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("SaneSettingsContainer(defaultTab: .general, selection: $selectedTab, windowSizing: .embedded)"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.general.color"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.shortcuts.color"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.content.color"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.storage.color"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.license.color"))
        #expect(settingsSource.contains("SaneSettingsIconSemantic.about.color"))
        #expect(!settingsSource.contains("struct SettingsGradientBackground"))
        #expect(!settingsSource.contains("struct VisualEffectBlur"))
        #expect(!settingsSource.contains("struct CompactSection<"))
        #expect(!settingsSource.contains("struct CompactRow<"))
        #expect(!settingsSource.contains("struct CompactToggle"))
        #expect(!settingsSource.contains("struct CompactDivider"))
        #expect(!settingsSource.contains("struct GlassGroupBoxStyle"))
        #expect(generalSettingsSource.contains("SaneLanguageSettingsRow(showsIcons: false)"))
        #expect(generalSettingsSource.contains("SaneClipSettingsCopy.menuBarIconListTitle"))
        let clipboardSettingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ClipboardSettingsView.swift"),
            encoding: .utf8
        )
        #expect(clipboardSettingsSource.contains("SaneClipSettingsCopy.removeButtonTitle"))
        #expect(settingsSource.contains("typealias ClipActionButtonStyle = SaneUI.SaneActionButtonStyle"))
        #expect(clipboardSettingsSource.contains(".buttonStyle(ClipActionButtonStyle())"))
        #expect(excludedAppsSource.contains("ClipActionButtonStyle(prominent: exists, compact: true, expandsHorizontally: true)"))
        #expect(generalSettingsSource.contains("Image(nsImage: popupSymbolImage(settings.menuBarIcon))"))
        #expect(generalSettingsActionsSource.contains("hierarchicalColor: .white"))
        #expect(generalSettingsActionsSource.contains("symbol.isTemplate = false"))
        #expect(settingsSource.contains("LicenseSettingsView(licenseService: licenseService, style: .panel)"))
        #expect(settingsSource.contains("SaneAboutView("))
        #expect(!settingsSource.contains("mailto:hi@saneapps.com"))
        #expect(!directSupportSource.contains("struct SaneSparkleRow"))
        #expect(directSupportSource.contains("#if os(macOS) && !APP_STORE && !SETAPP"))
        #expect(directSupportSource.contains("https://github.com/sponsors/MrSaneApps"))
        #expect(directSupportSource.contains("buttonTitle: \"Donate\""))
        #expect(directSupportSource.contains("buttonHelp: \"Donate on GitHub Sponsors\""))
        let appSourceForDirectSupport = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let launch = appSourceForDirectSupport.components(separatedBy: "func applicationDidFinishLaunching").dropFirst().first ?? ""
        let installAt = launch.range(of: "SaneClipDirectSupport.install()")
        let gateAt = launch.range(of: "presentExpiredTrialGateIfNeeded()")
        #expect(installAt != nil)
        #expect(gateAt != nil)
        if let installAt, let gateAt {
            #expect(installAt.lowerBound < gateAt.lowerBound)
        }
        #expect(!iosSettingsSource.contains("mailto:hi@saneapps.com"))
        #expect(iosSettingsSource.contains("githubRepo: \"SaneClip\""))
        #expect(!iosSettingsSource.contains("githubRepo: \"sane-apps/SaneClip\""))
    }

    @Test("Capture feature is wired into shortcuts and menus")
    func captureFeatureWiringIsPresent() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ClipboardSettingsView.swift"),
            encoding: .utf8
        )
        let shortcutsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ShortcutsSettingsView.swift"),
            encoding: .utf8
        )
        let captureWorkflowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/CaptureWorkflow.swift"),
            encoding: .utf8
        )
        let captureActionSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/SaneClipAppDelegate+Capture.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("static let captureScreenshot = Self(\"captureScreenshot\")"))
        #expect(appSource.contains("static let captureText = Self(\"captureText\")"))
        #expect(captureWorkflowSource.contains("Capture Screenshot..."))
        #expect(captureWorkflowSource.contains("Capture Text from Screen..."))
        #expect(appSource.contains("KeyboardShortcuts.onKeyUp(for: .showClipboardHistory)"))
        #expect(appSource.contains("KeyboardShortcuts.onKeyUp(for: .captureScreenshot)"))
        #expect(appSource.contains("KeyboardShortcuts.onKeyUp(for: .captureText)"))
        #expect(captureActionSource.contains("recognizedTextForScreenshot(result.image, language: ocrLanguage)"))
        #expect(captureActionSource.contains("ocrText: ocrText"))
        #expect(shortcutsSource.contains("KeyboardShortcuts.Recorder(for: .captureScreenshot)"))
        #expect(shortcutsSource.contains("KeyboardShortcuts.Recorder(for: .captureText)"))
        #expect(settingsSource.contains("SaneClipSettingsCopy.autoOCRScreenshotsLabel"))
        #expect(settingsSource.contains("CaptureOCRLanguage.allCases"))
    }

    @Test("History shortcut default uses reliable Command Shift Control Y shortcut")
    func historyShortcutDefaultUsesReliableCommandShiftControlY() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ShortcutsSettingsView.swift"),
            encoding: .utf8
        )
        let historyWindowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipAppDelegate+HistoryWindow.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("KeyboardShortcuts.setShortcut(.init(.y, modifiers: [.command, .shift, .control]), for: .showClipboardHistory)"))
        #expect(appSource.contains("migrateHistoryShortcutFromCommandShiftVIfNeeded()"))
        #expect(historyWindowSource.contains("toggleHistoryWindow()"))
        #expect(historyWindowSource.contains("window.title = \"SaneClip History\""))
        #expect(appSource.contains("historyShortcutReliableDefaultMigration_v234_controlY"))
        #expect(appSource.contains("KeyboardShortcuts.Shortcut(.v, modifiers: [.command, .shift])"))
        #expect(appSource.contains("KeyboardShortcuts.Shortcut(.v, modifiers: [.command, .option])"))
        #expect(!appSource.contains("CGEvent.tapCreate("))
        #expect(settingsSource.contains("Button(\"Reset\")"))
        #expect(settingsSource.contains("for: .showClipboardHistory"))
        #expect(settingsSource.contains("Restore Command-Shift-Control-Y for Show Clipboard History"))
        #expect(!appSource.contains("SaneClipShortcutDefaults"))
    }

    @Test("Capture implementation uses ScreenCaptureKit and Vision")
    func captureImplementationUsesAppleFrameworks() throws {
        let captureSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/ScreenCaptureService.swift"),
            encoding: .utf8
        )
        let ocrSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/CaptureOCRService.swift"),
            encoding: .utf8
        )

        #expect(captureSource.contains("SCContentSharingPickerObserver"))
        #expect(captureSource.contains("SCStreamOutput"))
        #expect(captureSource.contains("StreamFrameCapture(filter: filter, configuration: configuration, gate: gate)"))
        #expect(captureSource.contains("try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)"))
        #expect(captureSource.contains("stream.startCapture"))
        #expect(captureSource.contains("CMSampleBufferGetImageBuffer(sampleBuffer)"))
        #expect(!captureSource.contains("SCScreenshotManager.captureImage"))
        #expect(!captureSource.contains("hasRuntimeCaptureAccess"))
        #expect(!captureSource.contains("SCShareableContent.excludingDesktopWindows"))
        #expect(!captureSource.contains("guard ScreenCapturePermissionService.isGranted() else"))
        #expect(!captureSource.contains("ScreenCapturePermissionService.isGranted() || ScreenCapturePermissionService.requestAccess()"))
        #expect(captureSource.contains("ScreenCaptureError.screenCapturePermissionDenied"))
        #expect(captureSource.contains("configuration.allowedPickerModes = [.singleWindow, .singleDisplay]"))
        #expect(captureSource.contains("captureTimeoutTask = Task"))
        #expect(captureSource.contains("stillCaptureTimeoutNanoseconds"))
        #expect(captureSource.contains("ScreenCaptureError.timedOut"))
        #expect(captureSource.contains("!self.isResolvingSelection"))
        #expect(!captureSource.contains("SCScreenshotConfiguration"))
        #expect(!captureSource.contains("captureScreenshot(contentFilter: filter"))
        #expect(captureSource.contains("CGPreflightScreenCaptureAccess()"))
        #expect(captureSource.contains("CGRequestScreenCaptureAccess()"))
        #expect(captureSource.contains("nsError.domain == SCStreamErrorDomain as String"))
        #expect(captureSource.contains("nsError.code == -3801"))
        #expect(captureSource.contains("Privacy_ScreenCapture"))
        #expect(!captureSource.contains("SaneSystemSettingsDestination.screenRecording.open()"))
        #expect(ocrSource.contains("VNRecognizeTextRequest"))
        #expect(ocrSource.contains("request.recognitionLevel = .accurate"))
        #expect(ocrSource.contains("request.recognitionLanguages = [languageCode]"))
        #expect(ocrSource.contains("request.automaticallyDetectsLanguage = true"))
    }

    @Test("Capture text copy explains the screen selection and permission behavior")
    func captureTextCopyExplainsScreenSelectionAndPermissionBehavior() throws {
        let captureActionSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/SaneClipAppDelegate+Capture.swift"),
            encoding: .utf8
        )

        #expect(CaptureWorkflow.text.menuTitle == "Capture Text from Screen...")
        #expect(CaptureWorkflow.text.alertTitle == "Capture Text from Screen")
        #expect(captureActionSource.contains("presentScreenCapturePermissionAlert(title: workflow.alertTitle)"))
        #expect(captureActionSource.contains("SaneClip needs Screen Recording permission for Capture Screenshot and Capture Text from Screen."))
    }

    @Test("Capture duplicate triggers are ignored instead of alerting")
    func captureDuplicateRequestDoesNotShowErrorAlert() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Capture/SaneClipAppDelegate+Capture.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("} catch ScreenCaptureError.captureAlreadyInProgress {"))
        #expect(appSource.contains("} catch ScreenCaptureError.screenCapturePermissionDenied {"))
        #expect(appSource.contains("Capture request ignored because the picker is already active."))
        #expect(appSource.contains("Open Screen Recording Settings"))
    }

    @Test("Capture image preview exposes OCR workflow actions")
    func captureImagePreviewExposesOCRActions() throws {
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let sheetSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ImageCapturePreviewSheet.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )

        #expect(rowSource.contains("ImageCapturePreviewSheet(item: item, clipboardManager: clipboardManager)"))
        #expect(rowSource.contains("item.ocrPreview"))
        #expect(rowSource.contains("Copy OCR Text"))
        #expect(rowSource.contains("exportImageAsPNG(item: item)"))
        #expect(sheetSource.contains("Recognized Text"))
        #expect(sheetSource.contains("Copy Image"))
        #expect(sheetSource.contains("Copy OCR Text"))
        #expect(sheetSource.contains("Save As..."))
        #expect(historySource.contains("items.filter { $0.matchesSearch(searchText) }"))
    }

    @Test("Welcome copy no longer claims screenshots are disabled")
    func welcomeCopyMatchesCaptureFeature() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ClipboardSettingsView.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("Capture Screenshot and Capture Text from Screen need Screen Recording."))
        #expect(appSource.contains("Accessibility enables one-click paste and keyboard workflows."))
        #expect(appSource.contains("After granting it, quit and reopen SaneClip once before testing capture."))
        #expect(appSource.contains("Request Accessibility Access"))
        #expect(appSource.contains("Request Screen Recording"))
        #expect(appSource.contains("AXIsProcessTrustedWithOptions(options)"))
        #expect(appSource.contains("ScreenCapturePermissionService.requestAccess()"))
        #expect(appSource.contains("SaneSystemSettingsDestination.accessibility.open()"))
        #expect(!appSource.contains("Privacy_Accessibility"))
        #expect(!appSource.contains("\"No screenshots.\""))
        #expect(settingsSource.contains("SaneClipSettingsCopy.screenRecordingPermissionLabel"))
        #expect(settingsSource.contains("ScreenCapturePermissionService.openSettings()"))
    }

    @Test("Welcome onboarding resumes on the permissions page after relaunch")
    func welcomeOnboardingCanResumeAfterPermissionRestart() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("private let welcomeResumePageKey = \"welcomeResumePage\""))
        #expect(appSource.contains("private let permissionsWelcomePage = 5"))
        #expect(appSource.contains("private var welcomeResumePage: Int"))
        #expect(appSource.contains("clearWelcomeResumePage()"))
        #expect(appSource.contains("initialPage: welcomeResumePage"))
        #expect(appSource.contains("onPageChange: { [weak self] page in"))
        #expect(appSource.contains("self?.welcomeResumePage = page"))
        #expect(appSource.contains("welcomeResumePage = permissionsWelcomePage"))
    }

    @Test("Public docs match the current Basic and Pro matrix")
    func publicDocsMatchCurrentProductMatrix() throws {
        let readmeSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("README.md"),
            encoding: .utf8
        )
        let privacyHTMLSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("docs/privacy.html"),
            encoding: .utf8
        )
        let supportHTMLSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("docs/support.html"),
            encoding: .utf8
        )
        let encryptGuideSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("docs/how-to-encrypt-clipboard-history-mac.html"),
            encoding: .utf8
        )
        let websiteSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("docs/index.html"),
            encoding: .utf8
        )

        #expect(readmeSource.contains("Capture Screenshot into history"))
        #expect(readmeSource.contains("OCR Capture for text grabs and searchable screenshot sidecars"))
        #expect(readmeSource.contains("Resizable floating history window with remembered position"))
        #expect(readmeSource.contains("Drag clips out to other apps"))
        #expect(readmeSource.contains("Free iPhone/iPad companion app with optional private iCloud sync"))
        #expect(readmeSource.contains("History encryption (AES-256-GCM)"))
        #expect(readmeSource.contains("AES-256-GCM Encryption | ✅ Pro | ✅ Pro |"))
        #expect(privacyHTMLSource.contains("optional Pro setting"))
        #expect(privacyHTMLSource.contains("The direct download and App Store editions send no usage counts or analytics."))
        #expect(privacyHTMLSource.contains("The Setapp edition tells Setapp that the app is being used"))
        #expect(!privacyHTMLSource.contains("in any edition"))
        #expect(!privacyHTMLSource.contains("privacy-preserving aggregate counts"))
        #expect(!privacyHTMLSource.contains("SaneApps distribution service"))
        #expect(privacyHTMLSource.contains("include your clipboard contents, name, email, license key"))
        #expect(!privacyHTMLSource.contains("enabled by default"))
        #expect(supportHTMLSource.contains("Request Accessibility Access"))
        #expect(supportHTMLSource.contains("If you also enable Pro history encryption"))
        #expect(encryptGuideSource.contains("AES-256-GCM Encryption (Pro)"))
        #expect(encryptGuideSource.contains("Open Settings &gt; Privacy &gt; Security and enable Encrypt history at rest"))
        #expect(!encryptGuideSource.contains("Always On"))
        #expect(websiteSource.contains("How SaneClip Stacks Up"))
        #expect(websiteSource.contains("Here's how SaneClip Pro compares."))
        #expect(!websiteSource.contains("<span class=\"check\">&#10003;</span> Pro</td>"))
    }

    @Test("Settings screens keep readable typography and contrast tokens")
    func settingsScreensUseReadableTypography() throws {
        let settingsFiles = [
            "UI/Settings/SettingsView.swift",
            "UI/Settings/SnippetsSettingsView.swift",
            "UI/Settings/StorageStatsView.swift",
            "Core/Sync/SyncSettingsView.swift"
        ]
        let disallowedSubstrings = [
            ".font(.caption)",
            ".font(.caption2)",
            ".foregroundStyle(.secondary)",
            ".foregroundStyle(.tertiary)",
            ".font(.system(size: 9)",
            ".font(.system(size: 10)",
            ".font(.system(size: 11)"
        ]

        for relativePath in settingsFiles {
            let source = try String(
                contentsOf: projectRootURL().appendingPathComponent(relativePath),
                encoding: .utf8
            )

            for forbidden in disallowedSubstrings {
                #expect(
                    !source.contains(forbidden),
                    Comment("\(relativePath) still contains disallowed settings styling: \(forbidden)")
                )
            }
        }
    }

    @Test("Menu bar symbol images are template-rendered for system contrast")
    func menuBarTemplateImageUsesTemplateRendering() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("image?.isTemplate = true"))
        #expect(appSource.contains("button.image = menuBarTemplateImage(named: iconName)"))
    }

    @Test("Menu bar icon can be hidden without disabling app reopen history")
    func menuBarVisibilityToggleKeepsHistoryAccess() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/GeneralSettingsView.swift"),
            encoding: .utf8
        )
        let modelSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/SettingsModel.swift"),
            encoding: .utf8
        )

        #expect(modelSource.contains("var showMenuBarIcon: Bool"))
        #expect(settingsSource.contains("SaneClipSettingsCopy.showMenuBarIconLabel"))
        #expect(appSource.contains("statusItem.isVisible = SettingsModel.shared.showMenuBarIcon"))
        #expect(appSource.contains("handleMenuBarVisibilityChanged"))
        #expect(appSource.contains("func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool"))
        #expect(appSource.contains("showHistoryPopover()"))
    }

    @Test("No-keychain fallback stays in SaneClip standard defaults")
    func noKeychainFallbackUsesStandardDefaults() throws {
        let keychainSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Security/KeychainHelper.swift"),
            encoding: .utf8
        )

        #expect(keychainSource.contains(".standard"))
        #expect(!keychainSource.contains("UserDefaults(suiteName: \"com.saneclip.no-keychain\")"))
    }

    @Test("History and settings surfaces expose unlimited retention and smart clear")
    func historyAndSettingsExposeUnlimitedAndSmartClear() throws {
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/HistorySettingsView.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )

        #expect(settingsSource.contains("SettingsModel.proHistorySizeChoices"))
        #expect(settingsSource.contains("100 / 500 / Unlimited"))
        #expect(historySource.contains("Smart Clear"))
        #expect(historySource.contains("Clear Visible Disposable Items"))
        #expect(historySource.contains("Keeps pinned, tagged, noted, and non-default collection items."))
    }

    @Test("Context menu Pro gates use lock labels instead of price labels")
    func contextMenuProGatesUseLockLabels() throws {
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let snippetsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/SnippetsSettingsView.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ClipboardRulesSection.swift"),
            encoding: .utf8
        )
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let menuSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipAppDelegate+Menus.swift"),
            encoding: .utf8
        )

        #expect(rowSource.contains("private func lockedMenuTitle(_ title: String) -> String"))
        #expect(rowSource.contains("\\(title) Pro \\u{1F512}"))
        #expect(rowSource.contains("isPinned ? \"Unpin\" : \"Pin\""))
        #expect(rowSource.contains("Button(isPro ? \"Paste as Plain Text\" : lockedMenuTitle(\"Paste as Plain Text\"))"))
        #expect(rowSource.contains("Button(lockedMenuTitle(\"Paste As...\"))"))
        #expect(rowSource.contains("Button(isPro ? \"Add to Paste Stack\" : lockedMenuTitle(\"Paste Stack\"))"))
        #expect(rowSource.contains("Button(lockedMenuTitle(\"Organize Items\"))"))
        #expect(rowSource.contains("Button(isPro ? \"Add Note...\" : lockedMenuTitle(\"Add Note...\"))"))
        #expect(!rowSource.contains("upgradePriceLabel"))
        #expect(!rowSource.contains("Unlock with Pro"))
        #expect(!rowSource.contains("Pin — \\(upgradePriceLabel)"))
        #expect(!rowSource.contains("Paste Stack — \\(upgradePriceLabel)"))
        #expect(!rowSource.contains("Remove Note — \\(upgradePriceLabel)"))
        #expect(snippetsSource.contains("Text(\"Pro\")"))
        #expect(snippetsSource.contains("Button(\"Snippets Pro \\u{1F512}\")"))
        #expect(snippetsSource.contains("Button(\"Paste Now\")"))
        #expect(snippetsSource.contains("clipboardManager?.pasteSnippet(snippet)"))
        #expect(snippetsSource.contains("Text(\"Add Snippet\")"))
        #expect(!snippetsSource.contains("Add Snippet \\u{1F512}"))
        #expect(!snippetsSource.contains("Upgrade — \\(licenseService?.displayPriceLabel"))
        #expect(!snippetsSource.contains("Unlock Pro — \\(licenseService?.displayPriceLabel"))
        #expect(historySource.contains("Text(\"Pro\")"))
        #expect(!historySource.contains("Upgrade to Pro — \\(licenseService?.displayPriceLabel"))
        #expect(settingsSource.contains("ProLockedRow(label: \"These settings require SaneClip Pro\""))
        #expect(settingsSource.contains("Text(LocalizedStringKey(label))"))
        #expect(!settingsSource.contains("Text(\"Upgrade — \\(licenseService?.displayPriceLabel"))
        #expect(menuSource.contains("String(localized: \"Snippets Pro\") + \" \\u{1F512}\", action: #selector(showSnippetsUpsell)"))
        #expect(appSource.contains("var captureTextMenuItemTitle: String {"))
        #expect(appSource.contains("licenseService.isPro ? CaptureWorkflow.text.menuTitle : \"Capture Text from Screen Pro 🔒\""))
        #expect(appSource.contains("@objc func showSnippetsUpsell()"))
    }

    @Test("Mac pinning matches the advertised free tier")
    func macPinningMatchesAdvertisedFreeTier() throws {
        let clipboardManagerSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let proFeatureSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("ProFeature.swift"),
            encoding: .utf8
        )

        #expect(clipboardManagerSource.contains("func togglePin(item: ClipboardItem) {"))
        #expect(!clipboardManagerSource.contains("ProUpsellWindow.show(feature: ProFeature.pinning"))
        #expect(rowSource.contains("private var pinMenuTitle: String {\n        isPinned ? \"Unpin\" : \"Pin\"\n    }"))
        #expect(proFeatureSource.contains("case organization = \"Organize Items\""))
        #expect(!proFeatureSource.contains("case pinning = \"Pin Items\""))
    }

    @Test("Basic mode can pin and unpin items on Mac")
    @MainActor
    func basicModeCanPinAndUnpinItemsOnMac() {
        withClipboardManagerState { manager in
            let item = ClipboardItem(content: .text("Pinned from Basic mode"))
            manager.history = [item]

            manager.togglePin(item: item)
            #expect(manager.pinnedItems.map(\.id) == [item.id])

            manager.togglePin(item: item)
            #expect(manager.pinnedItems.isEmpty)
        }
    }

    @Test("Menu bar popover uses standard anchor positioning")
    func menuBarPopoverUsesStandardAnchorPositioning() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let historyWindowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipAppDelegate+HistoryWindow.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )

        #expect(historyWindowSource.contains("popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)"))
        #expect(historyWindowSource.contains("resetHistoryPopoverSize()"))
        #expect(historyWindowSource.contains("popover.contentViewController?.preferredContentSize = size"))
        #expect(historySource.contains("static let popoverWidth: CGFloat = 320"))
        #expect(historySource.contains("static let popoverMinHeight: CGFloat = 500"))
        #expect(!appSource.contains("let buttonRect = button.convert(button.bounds, to: nil)"))
        #expect(!appSource.contains("let screenRect = buttonWindow.convertToScreen(buttonRect)"))
        #expect(!appSource.contains("popoverWindow.setFrameOrigin(newOrigin)"))
    }

    @Test("Reopening the running app opens history through the licensed route")
    func appReopenOpensHistoryThroughLicensedRoute() throws {
        let appSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"),
            encoding: .utf8
        )
        let historyWindowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("SaneClipAppDelegate+HistoryWindow.swift"),
            encoding: .utf8
        )

        #expect(appSource.contains("func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool"))
        #expect(appSource.contains("showHistoryPopover()"))
        #expect(appSource.contains("return false"))
        #expect(historyWindowSource.contains("func showHistoryWindow()"))
        #expect(historyWindowSource.contains("historyWindow.orderFrontRegardless()"))
    }

    @Test("Render settings screenshots when requested")
    @MainActor
    func renderSettingsScreenshots() throws {
        guard let rawOutputDir = screenshotOutputDirectory()
        else {
            return
        }

        let outputDir = URL(
            fileURLWithPath: NSString(string: rawOutputDir).expandingTildeInPath,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                GeneralSettingsView()
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-general-render.png")
        )

        let sharedSettings = SettingsModel.shared
        let originalMaxHistorySize = sharedSettings.maxHistorySize
        defer { sharedSettings.maxHistorySize = originalMaxHistorySize }

        let previewHistoryKeychain = MockKeychainService()
        let recentValidation = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-300))
        try previewHistoryKeychain.set("test-license-key", forKey: "license_key")
        try previewHistoryKeychain.set(recentValidation, forKey: "last_validation")
        try previewHistoryKeychain.set("pro@example.com", forKey: "license_email")
        let previewHistoryLicenseService = try LicenseService(
            appName: "SaneClip",
            purchaseBackend: .direct(checkoutURL: #require(URL(string: "https://saneclip.com"))),
            keychain: previewHistoryKeychain
        )
        previewHistoryLicenseService.checkCachedLicense()
        sharedSettings.maxHistorySize = 0

        try renderPNG(
            ZStack(alignment: .topLeading) {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                HistorySettingsView(licenseService: previewHistoryLicenseService)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 1900),
            size: CGSize(width: 1000, height: 1900),
            to: outputDir.appendingPathComponent("settings-general-history-render.png")
        )

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                ShortcutsSettingsView(licenseService: nil)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-shortcuts-render.png")
        )

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SnippetsSettingsView(licenseService: nil)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-snippets-render.png")
        )

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SyncSettingsView()
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-sync-render.png")
        )

        // Isolated mode forces sync off, so this preview opts out and puts the saved setting back.
        let savedSyncEnabled = UserDefaults.standard.object(forKey: "syncEnabled")
        defer { UserDefaults.standard.set(savedSyncEnabled, forKey: "syncEnabled") }
        let previewSyncCoordinator = PreviewSyncCoordinator(isolatedAIQAMode: false)
        previewSyncCoordinator.isSyncEnabled = true
        #expect(previewSyncCoordinator.isSyncEnabled)
        previewSyncCoordinator.syncStatus = .idle
        previewSyncCoordinator.lastSyncDate = Date().addingTimeInterval(-120)
        previewSyncCoordinator.connectedDevices = ["MacBook Pro", "iPhone"]

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SyncSettingsView(coordinator: previewSyncCoordinator)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 860),
            size: CGSize(width: 1000, height: 860),
            to: outputDir.appendingPathComponent("settings-sync-enabled-render.png")
        )

        previewSyncCoordinator.isSyncingNow = true
        previewSyncCoordinator.syncStatus = .syncing
        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SyncSettingsView(coordinator: previewSyncCoordinator)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 860),
            size: CGSize(width: 1000, height: 860),
            to: outputDir.appendingPathComponent("settings-sync-running-render.png")
        )

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                StorageStatsView()
                    .padding(20)
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-storage-render.png")
        )

        let previewLicenseService = LicenseService(
            appName: "SaneClip",
            purchaseBackend: .appStore(productID: "com.saneclip.app.pro.unlock")
        )
        let previewAboutLicenses = [
            SaneAboutView.LicenseEntry(
                name: "KeyboardShortcuts",
                url: "https://github.com/sindresorhus/KeyboardShortcuts",
                text: "MIT License"
            )
        ]
        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SaneSettingsPage {
                    LicenseSettingsView(licenseService: previewLicenseService, style: .panel)
                }
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-license-render.png")
        )

        try renderPNG(
            ZStack {
                renderBackdrop.opacity(0.3)
                    .ignoresSafeArea()
                SaneAboutView(
                    appName: "SaneClip",
                    githubRepo: "SaneClip",
                    diagnosticsService: .shared,
                    licenses: previewAboutLicenses
                )
            }
            .preferredColorScheme(.dark)
            .frame(width: 1000, height: 760),
            size: CGSize(width: 1000, height: 760),
            to: outputDir.appendingPathComponent("settings-about-render.png")
        )

        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-general-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-general-history-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-shortcuts-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-snippets-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-sync-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-sync-enabled-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-sync-running-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-storage-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-license-render.png").path))
        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("settings-about-render.png").path))
    }

    @Test("Render history screenshot when requested")
    @MainActor
    func renderHistoryScreenshot() throws {
        guard let rawOutputDir = screenshotOutputDirectory()
        else {
            return
        }

        let outputDir = URL(
            fileURLWithPath: NSString(string: rawOutputDir).expandingTildeInPath,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        try withClipboardManagerState { manager in
            let pinned = ClipboardItem(
                content: .text("Pinned reference clip for launch day"),
                sourceAppName: "Notes",
                tags: ["launch"],
                collection: "Planning",
                note: "Keep"
            )
            let tagged = ClipboardItem(
                content: .text("Support template with reusable copy"),
                sourceAppName: "Safari",
                tags: ["support"]
            )
            let noted = ClipboardItem(
                content: .text("Customer quote worth saving"),
                sourceAppName: "Messages",
                note: "Potential testimonial"
            )
            let collected = ClipboardItem(
                content: .text("Terminal snippet for release cleanup"),
                sourceAppName: "Terminal",
                collection: "Ops"
            )
            let disposable = ClipboardItem(
                content: .text("Temporary build number 2214"),
                sourceAppName: "Xcode"
            )
            let capturedImage = ClipboardItem(
                content: .image(makeTestImage()),
                sourceAppName: "Screen Capture",
                title: "Screenshot receipt",
                tags: ["capture"],
                collection: "Captures",
                ocrText: "Invoice total $42.00"
            )

            manager.history = [capturedImage, disposable, collected, noted, tagged, pinned]
            manager.pinnedItems = [pinned]
            manager.pasteStack = [disposable]

            try renderPNG(
                ZStack {
                    renderBackdrop.opacity(0.3)
                        .ignoresSafeArea()
                    ClipboardHistoryView(clipboardManager: manager, licenseService: nil)
                        .padding(18)
                }
                .preferredColorScheme(.dark)
                .frame(width: 980, height: 760),
                size: CGSize(width: 980, height: 760),
                to: outputDir.appendingPathComponent("history-smart-clear-render.png")
            )
        }

        #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent("history-smart-clear-render.png").path))
    }

    @Test("Render Glenn thread 994 proof screenshots when requested")
    @MainActor
    func renderGlenn994ProofScreenshots() throws {
        guard let rawOutputDir = screenshotOutputDirectory()
        else {
            return
        }

        let outputDir = URL(
            fileURLWithPath: NSString(string: rawOutputDir).expandingTildeInPath,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let proLicense = try makePreviewProLicense()
        let settings = SettingsModel.shared
        let originalFloatingWindowSetting = settings.useFloatingHistoryWindow
        defer { settings.useFloatingHistoryWindow = originalFloatingWindowSetting }

        try withClipboardManagerState { manager in
            let first = ClipboardItem(content: .text("Plain text 1 from Glenn's merge queue proof"), sourceAppName: "Safari")
            let second = ClipboardItem(content: .text("Plain text 2 queued for merge"), sourceAppName: "Notes")
            let third = ClipboardItem(content: .text("Plain text 3 kept visible below the queue controls"), sourceAppName: "Xcode")
            manager.history = [first, second, third]
            manager.pasteStack = [first, second]
            let mergeIDs = Set([first.id, second.id])

            try renderPNG(
                ClipboardHistoryView(
                    clipboardManager: manager,
                    licenseService: nil,
                    previewInitialMergeQueueIDs: mergeIDs
                )
                .preferredColorScheme(.dark)
                .frame(width: 320, height: 500),
                size: CGSize(width: 320, height: 500),
                to: outputDir.appendingPathComponent("glenn-994-basic-bug1-merge-queue-footer-fixed.png")
            )

            try renderPNG(
                ClipboardHistoryView(
                    clipboardManager: manager,
                    licenseService: nil,
                    previewInitialMergeQueueIDs: []
                )
                .preferredColorScheme(.dark)
                .frame(width: 320, height: 500),
                size: CGSize(width: 320, height: 500),
                to: outputDir.appendingPathComponent("glenn-994-basic-bug1a-clear-queue-footer-fixed.png")
            )

            try renderPNG(
                ClipboardHistoryView(
                    clipboardManager: manager,
                    licenseService: proLicense,
                    previewInitialMergeQueueIDs: mergeIDs
                )
                .preferredColorScheme(.dark)
                .frame(width: 320, height: 500),
                size: CGSize(width: 320, height: 500),
                to: outputDir.appendingPathComponent("glenn-994-bug1-merge-queue-footer-fixed.png")
            )

            try renderPNG(
                ClipboardHistoryView(
                    clipboardManager: manager,
                    licenseService: proLicense,
                    previewInitialMergeQueueIDs: []
                )
                .preferredColorScheme(.dark)
                .frame(width: 320, height: 500),
                size: CGSize(width: 320, height: 500),
                to: outputDir.appendingPathComponent("glenn-994-bug1a-clear-queue-footer-fixed.png")
            )
        }

        let longClip = String(repeating: "Edited clipboard item content stays scrollable while Save and Cancel remain visible. ", count: 10)
        try renderPNG(
            EditClipboardItemSheet(
                title: .constant("Support clip"),
                text: .constant(longClip),
                tags: .constant("support, glenn"),
                collection: .constant("Review"),
                note: .constant("Buttons must stay visible at the old failing sheet height."),
                onSave: {},
                onCancel: {}
            )
            .preferredColorScheme(.dark)
            .frame(width: 450, height: 420),
            size: CGSize(width: 450, height: 420),
            to: outputDir.appendingPathComponent("glenn-994-bug2-edit-sheet-buttons-visible.png")
        )

        let rules = ClipboardRulesManager.shared
        let originalRules = (
            rules.stripTrackingParams,
            rules.autoTrimWhitespace,
            rules.normalizeLineEndings,
            rules.removeDuplicateSpaces,
            rules.lowercaseURLs
        )
        defer {
            rules.stripTrackingParams = originalRules.0
            rules.autoTrimWhitespace = originalRules.1
            rules.normalizeLineEndings = originalRules.2
            rules.removeDuplicateSpaces = originalRules.3
            rules.lowercaseURLs = originalRules.4
        }

        rules.stripTrackingParams = false
        rules.autoTrimWhitespace = false
        rules.normalizeLineEndings = false
        rules.removeDuplicateSpaces = false
        rules.lowercaseURLs = false
        try renderPNG(
            glennRulesProofView(license: proLicense),
            size: CGSize(width: 540, height: 520),
            to: outputDir.appendingPathComponent("glenn-994-bug3-rules-before-toggle.png")
        )

        rules.stripTrackingParams = true
        rules.autoTrimWhitespace = true
        try renderPNG(
            glennRulesProofView(license: proLicense),
            size: CGSize(width: 540, height: 520),
            to: outputDir.appendingPathComponent("glenn-994-bug3-rules-after-toggle.png")
        )

        settings.useFloatingHistoryWindow = false
        try renderPNG(
            glennFloatingWindowSettingsProofView(license: nil),
            size: CGSize(width: 640, height: 620),
            to: outputDir.appendingPathComponent("glenn-994-basic-floating-window-pro-gated.png")
        )

        settings.useFloatingHistoryWindow = true
        try renderPNG(
            glennFloatingWindowSettingsProofView(license: proLicense),
            size: CGSize(width: 640, height: 620),
            to: outputDir.appendingPathComponent("glenn-994-pro-floating-window-toggle.png")
        )

        let requiredScreenshots = [
            "glenn-994-basic-bug1-merge-queue-footer-fixed.png",
            "glenn-994-basic-bug1a-clear-queue-footer-fixed.png",
            "glenn-994-bug1-merge-queue-footer-fixed.png",
            "glenn-994-bug1a-clear-queue-footer-fixed.png",
            "glenn-994-bug2-edit-sheet-buttons-visible.png",
            "glenn-994-bug3-rules-before-toggle.png",
            "glenn-994-bug3-rules-after-toggle.png",
            "glenn-994-basic-floating-window-pro-gated.png",
            "glenn-994-pro-floating-window-toggle.png"
        ]
        for filename in requiredScreenshots {
            #expect(FileManager.default.fileExists(atPath: outputDir.appendingPathComponent(filename).path))
        }
    }

    @Test("SettingsModel round-trips excluded apps through fresh initialization")
    @MainActor
    func settingsModelExcludedAppsRoundTrip() {
        let settings = SettingsModel.shared
        let originalExcluded = settings.excludedApps
        defer { settings.excludedApps = originalExcluded }

        settings.excludedApps = ["com.test.one", "com.test.two"]

        let reloaded = SettingsModel()
        #expect(reloaded.excludedApps == ["com.test.one", "com.test.two"])
    }

    @MainActor
    private func renderPNG(_ view: some View, size: CGSize, to url: URL) throws {
        let controller = NSHostingController(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.backgroundColor = .windowBackgroundColor
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))

        let renderView = controller.view
        guard let bitmap = renderView.bitmapImageRepForCachingDisplay(in: renderView.bounds) else {
            Issue.record("Failed to render screenshot for \(url.lastPathComponent)")
            return
        }

        renderView.cacheDisplay(in: renderView.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            Issue.record("Failed to encode screenshot for \(url.lastPathComponent)")
            return
        }

        try png.write(to: url, options: .atomic)
        window.orderOut(nil)
    }

    @MainActor
    private func makePreviewProLicense() throws -> LicenseService {
        let keychain = MockKeychainService()
        let recentValidation = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-300))
        try keychain.set("test-license-key", forKey: "license_key")
        try keychain.set(recentValidation, forKey: "last_validation")
        try keychain.set("pro@example.com", forKey: "license_email")
        let service = try LicenseService(
            appName: "SaneClip",
            purchaseBackend: .direct(checkoutURL: #require(URL(string: "https://saneclip.com"))),
            keychain: keychain
        )
        service.checkCachedLicense()
        return service
    }

    @MainActor
    private func glennRulesProofView(license: LicenseService) -> some View {
        ZStack {
            renderBackdrop.opacity(0.3)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                ClipboardRulesSection(licenseService: license)
                    .frame(maxWidth: 460, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .frame(width: 540, height: 520)
    }

    @MainActor
    private func glennFloatingWindowSettingsProofView(license: LicenseService?) -> some View {
        ZStack {
            renderBackdrop.opacity(0.3)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                ClipboardSettingsView(licenseService: license)
                    .frame(maxWidth: 560, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .frame(width: 640, height: 620)
    }

    private func screenshotOutputDirectory() -> String? {
        if let rawOutputDir = ProcessInfo.processInfo.environment["SANECLIP_SCREENSHOT_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !rawOutputDir.isEmpty {
            return rawOutputDir
        }

        return nil
    }
}
