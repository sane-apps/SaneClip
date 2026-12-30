// swiftlint:disable file_length
import AppKit
import Combine
import os.log
import SaneUI
import SwiftUI
import UniformTypeIdentifiers
#if !APP_STORE
    @preconcurrency import ApplicationServices
#endif
#if APP_STORE
    import UserNotifications
#endif
import WidgetKit

@MainActor
@Observable
// swiftlint:disable:next type_body_length
class ClipboardManager {
    static var shared: ClipboardManager!

    #if !APP_STORE
        nonisolated static let accessibilityAlertTitle = "Auto-Paste Needs Access"
        nonisolated static let accessibilityAlertMessage = "Clip copied. Enable Accessibility for one-key paste.\nAlready enabled? Quit and reopen."
        nonisolated static let accessibilityOpenButtonTitle = "Open Access"
        nonisolated static let accessibilityRetryButtonTitle = "Retry"
        nonisolated static let accessibilityManualButtonTitle = "Manual"
    #endif

    /// Free tier history cap — Pro users get unlimited.
    nonisolated static let freeHistoryCap = 50
    nonisolated static let captureSourceAppName = "Screen Capture"
    nonisolated static let isolatedAIQAFlag = "--saneclip-isolated-ai-qa"
    nonisolated static let noKeychainFlag = "--sane-no-keychain"
    nonisolated static let isolatedAIQAFixtureID = UUID(uuidString: "00000000-0000-4000-8000-00000000A10A")!
    nonisolated static let isolatedAIQAFixtureText =
        "The quarterly release review highlighted three simple improvements for the team: " +
        "trimming redundant status updates, keeping release notes short and direct, and " +
        "running isolated checks before publishing builds."
    nonisolated static let isolatedAIQAFixtureSourceAppName = "SaneClip QA Fixture"

    nonisolated static func isIsolatedAIQAModeEnabled(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        arguments.contains(isolatedAIQAFlag) && arguments.contains(noKeychainFlag)
    }

    static func makeIsolatedAIQAFixtureItem(timestamp: Date = Date()) -> ClipboardItem {
        ClipboardItem(
            id: isolatedAIQAFixtureID,
            content: .text(isolatedAIQAFixtureText),
            timestamp: timestamp,
            sourceAppBundleID: nil,
            sourceAppName: isolatedAIQAFixtureSourceAppName
        )
    }

    nonisolated static let isolatedAIQAClipsKey = "SANECLIP_QA_CLIPS"

    /// Clips for screenshots and QA. Read only inside isolated mode, held in memory, never saved.
    /// An item whose text is "[Image]" shows the app icon.
    static func isolatedAIQAItems(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [ClipboardItem] {
        guard let json = environment[isolatedAIQAClipsKey],
              let saved = try? JSONDecoder().decode([SavedClipboardItem].self, from: Data(json.utf8))
        else { return [makeIsolatedAIQAFixtureItem()] }
        return saved.map { item in
            ClipboardItem(
                id: item.id,
                content: item.text == "[Image]" ? .image(NSImage(named: NSImage.applicationIconName) ?? NSImage()) : .text(item.text),
                timestamp: item.timestamp,
                sourceAppBundleID: item.sourceAppBundleID,
                sourceAppName: item.sourceAppName,
                pasteCount: item.pasteCount,
                title: item.title,
                tags: item.tags,
                collection: item.collection,
                note: item.note,
                ocrText: item.ocrText,
                modificationDate: item.modificationDate
            )
        }
    }

    enum CaptureImportError: LocalizedError {
        case imageTooLarge
        case textTooLarge
        case emptyText

        var errorDescription: String? {
            switch self {
            case .imageTooLarge:
                "The captured image is larger than your current image capture limit."
            case .textTooLarge:
                "The captured text is larger than your current text capture limit."
            case .emptyText:
                "No text was found in the captured content."
            }
        }
    }

    struct HistoryClearPlan {
        let matchedCount: Int
        let protectedCount: Int
        let removableIDs: Set<UUID>

        var removableCount: Int {
            removableIDs.count
        }
    }

    nonisolated static func usesUnlimitedHistory(maxHistorySize: Int, isPro: Bool) -> Bool {
        isPro && SettingsModel.isUnlimitedHistorySize(maxHistorySize)
    }

    nonisolated static func historyLimit(maxHistorySize: Int, isPro: Bool) -> Int {
        if usesUnlimitedHistory(maxHistorySize: maxHistorySize, isPro: isPro) {
            return .max
        }
        let normalized = SettingsModel.normalizedMaxHistorySize(maxHistorySize)
        if isPro {
            return max(normalized, 1)
        }
        let configured = normalized == SettingsModel.unlimitedHistoryValue ? freeHistoryCap : normalized
        return min(max(configured, 1), freeHistoryCap)
    }

    nonisolated static func isProtectedFromSmartClear(item: ClipboardItem, isPinned: Bool) -> Bool {
        if isPinned {
            return true
        }
        if !item.tags.isEmpty {
            return true
        }
        if item.collection != "Default" {
            return true
        }
        if let note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return true
        }
        return false
    }

    nonisolated static func shouldSkipSensitiveTextCapture(_ text: String) -> Bool {
        SensitiveDataDetector.shared.detect(in: text).contains(.password)
    }

    nonisolated static let knownPasswordManagerBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword",
        "com.bitwarden.desktop",
        "com.dashlane.dashlane",
        "com.lastpass.lastpass",
        "com.wsigenesis.1Password7",
        "org.keepassxc.keepassxc"
    ]

    /// A data file that is on disk but could not be read. Its bytes are copied aside and it is
    /// not written again until it loads or the customer starts a new one.
    struct UnreadableFile: Equatable {
        let original: URL
        let copy: URL?

        static func setAside(_ file: URL, now: Date = Date()) -> UnreadableFile {
            let folder = file.deletingLastPathComponent()
            let stem = file.deletingPathExtension().lastPathComponent + "-unreadable-"
            let manager = FileManager.default
            let earlier = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(stem) }
            // The same file fails again at each launch. One copy is enough.
            if let same = earlier.first(where: { manager.contentsEqual(atPath: $0.path, andPath: file.path) }) {
                return UnreadableFile(original: file, copy: same)
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let copy = folder.appendingPathComponent("\(stem)\(formatter.string(from: now)).json")
            do {
                try manager.copyItem(at: file, to: copy)
                return UnreadableFile(original: file, copy: copy)
            } catch {
                return UnreadableFile(original: file, copy: nil)
            }
        }
    }

    var history: [ClipboardItem] = []
    var pinnedItems: [ClipboardItem] = []
    var pasteStack: [ClipboardItem] = []
    var mergeQueueIDs: Set<UUID> = []
    var isPasteStackMode: Bool {
        !pasteStack.isEmpty
    }

    var canUndoLastStackPaste: Bool {
        lastPastedFromStack != nil
    }

    /// When on, every new copy is automatically appended to the paste stack
    /// (build-by-copying). A transient, opt-in mode — off by default and never
    /// persisted, so normal copying is unaffected until the user turns it on.
    var isRecordingStack: Bool = false

    /// Upper bound on the paste stack so build-by-copying can't grow without
    /// limit; the oldest queued item drops off once the cap is reached.
    static let pasteStackCap = 50
    private var lastChangeCount: Int = 0
    private var lastPastedFromStack: ClipboardItem?

    /// License service for Pro feature gating. A licence change never trims history:
    /// a trial that ends, a refused key or an unreadable Keychain must not delete a clip.
    var licenseService: LicenseService?

    /// Set when history.json is there but cannot be read. Nothing is saved until it loads.
    private(set) var unreadableHistory: UnreadableFile?
    @ObservationIgnored private var nextHistoryLoadRetry = Date.distantPast
    /// Saves written to disk since launch. Tests and measurements read it.
    @ObservationIgnored private(set) var historySaveCount = 0

    /// Tracks the pasteboard changeCount at which our last self-write completed.
    /// checkClipboard() skips processing while changeCount hasn't advanced past this value.
    /// This is more robust than a simple boolean because it handles the dual changeCount
    /// increment from clearContents()+setString() and survives timing edge cases.
    private var selfWriteChangeCount: Int = 0
    /// Backward-compatible accessor for external callers (e.g. URLSchemeHandler).
    /// Setting to true snapshots a high changeCount; setting to false clears suppression.
    var isSelfWrite: Bool {
        get { selfWriteChangeCount > 0 }
        set { selfWriteChangeCount = newValue ? Int.max : 0 }
    }

    func markSelfWriteCompleted(changeCount: Int = NSPasteboard.general.changeCount) {
        selfWriteChangeCount = changeCount
    }

    /// Whether a paste operation is currently in flight (prevents overlapping Cmd+V simulations)
    private var isPasting = false
    private var suppressPermissionPromptUntil: Date?
    private let permissionPromptCooldown: TimeInterval = 120
    private var lastClipboardContent: String?
    private var lastCopyTime: Date?
    private var timer: Timer?
    private var ignoreNextCapture = false
    private var capturePausedUntil: Date?
    private var capturePauseDisplayTick = 0
    private var lastCapturePauseRemainingSecond: Int?
    private var maxHistorySize: Int {
        SettingsModel.shared.maxHistorySize
    }

    let isIsolatedAIQAMode: Bool
    var isMonitoringActive: Bool { timer != nil }
    private let persistenceEnabled: Bool
    /// Test-only root. Production stays on Application Support.
    private let storageDirectoryOverride: URL?
    private let pinDefaults: UserDefaults?
    private var usesIsolatedStorage: Bool { storageDirectoryOverride != nil || isIsolatedAIQAMode }
    private let logger = Logger(subsystem: "com.saneclip.app", category: "ClipboardManager")

    /// Records a positive user action for review prompt consideration.
    private func recordPositiveUserAction() {
        #if APP_STORE
            Task { @MainActor in
                AppReviewService.recordPositiveAction()
            }
        #endif
    }

    var isCapturePaused: Bool {
        guard let capturePausedUntil else { return false }
        if Date() >= capturePausedUntil {
            self.capturePausedUntil = nil
            return false
        }
        return true
    }

    var capturePauseRemainingText: String? {
        _ = capturePauseDisplayTick
        return Self.capturePauseRemainingText(until: capturePausedUntil)
    }

    nonisolated static func capturePauseRemainingText(until capturePausedUntil: Date?, now: Date = Date()) -> String? {
        guard let capturePausedUntil, now < capturePausedUntil else { return nil }
        let remaining = max(0, Int(capturePausedUntil.timeIntervalSince(now)))
        let minutes = remaining / 60
        let seconds = remaining % 60
        if minutes > 0 {
            return "\(minutes)m \(seconds)s"
        }
        return "\(seconds)s"
    }

    // Security: Types to ignore — only ConcealedType (passwords/secrets) and
    // AutoGeneratedType (generated passwords). TransientType is intentionally NOT
    // included because many non-password apps set it alongside legitimate content
    // (e.g. browser image copies), and the ignoredBundleIDs check already catches
    // actual password managers.
    private let ignoredTypes: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
    ]

    // Security: Bundle IDs to ignore (password managers)
    private let ignoredBundleIDs = ClipboardManager.knownPasswordManagerBundleIDs

    // Only normal installs use the customer's pins. Never resolve them in QA.
    static func pinPreferences(
        testHost: Bool, scratch: Bool, isolated: Bool, injected: UserDefaults?
    ) -> UserDefaults? {
        guard !isolated else { return nil }
        if testHost { return scratch && injected !== UserDefaults.standard ? injected : nil }
        return scratch ? nil : .standard
    }

    init(
        startMonitoring: Bool = true,
        loadPersistedState: Bool = true,
        persistenceEnabled: Bool = true,
        storageDirectory: URL? = nil,
        isolatedAIQAMode: Bool = false,
        testPinDefaults: UserDefaults? = nil
    ) {
        pinDefaults = Self.pinPreferences(
            testHost: ClipPreferences.isTestHost, scratch: storageDirectory != nil,
            isolated: isolatedAIQAMode, injected: testPinDefaults
        )
        self.isIsolatedAIQAMode = isolatedAIQAMode
        let allowStorage = !ClipPreferences.isTestHost || storageDirectory != nil
        self.persistenceEnabled = !isolatedAIQAMode && allowStorage && persistenceEnabled
        self.storageDirectoryOverride = isolatedAIQAMode ? nil : storageDirectory
        if isolatedAIQAMode {
            lastChangeCount = 0
            history = Self.isolatedAIQAItems()
            pinnedItems = []
            pasteStack = []
            mergeQueueIDs = []
            return
        }
        lastChangeCount = ClipPreferences.isTestHost ? 0 : NSPasteboard.general.changeCount
        if startMonitoring, !ClipPreferences.isTestHost {
            self.startMonitoring()
        }
        if loadPersistedState, allowStorage {
            loadHistory()
            loadPasteStack()
        }
    }

    func prepareForIsolatedAIQATermination() {
        guard isIsolatedAIQAMode else { return }
        timer?.invalidate()
        timer = nil
        history.removeAll()
        pinnedItems.removeAll()
        pasteStack.removeAll()
        mergeQueueIDs.removeAll()
        lastPastedFromStack = nil
    }

    private func startMonitoring() {
        guard !isIsolatedAIQAMode else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkClipboard()
            }
        }
    }

    private func checkClipboard(on testPasteboard: NSPasteboard? = nil) {
        guard !isIsolatedAIQAMode else { return }
        retryHistoryLoadIfDue()

        // Cleanup expired items periodically
        cleanupExpiredItems()
        refreshCapturePauseDisplayTick()

        // Tests must never capture what is on the real clipboard.
        guard !ClipPreferences.isTestHost || testPasteboard != nil else { return }
        let pasteboard = testPasteboard ?? NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        // Skip if we just wrote to the pasteboard ourselves (paste-as-transform, snippets, etc.)
        // Uses changeCount tracking: suppresses until pasteboard advances past our write.
        if selfWriteChangeCount > 0 {
            let swc = selfWriteChangeCount
            let cc = pasteboard.changeCount
            if cc <= swc {
                logger.info("Self-write suppressed: changeCount \(cc) <= selfWrite \(swc)")
                return
            }
            logger.info("Self-write cleared: changeCount \(cc) > selfWrite \(swc)")
            selfWriteChangeCount = 0
        }

        if isCapturePaused {
            logger.debug("Capture paused, skipping clipboard update")
            return
        }

        if ignoreNextCapture {
            ignoreNextCapture = false
            logger.info("Ignored one clipboard change by user request")
            return
        }

        // Security checks
        guard !containsTransientTypes(pasteboard) else { return }

        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let sourceAppBundleID = frontmostApp?.bundleIdentifier
        let sourceAppName = frontmostApp?.localizedName

        guard !isExcludedApp(bundleID: sourceAppBundleID, name: sourceAppName) else { return }
        // Process content
        processClipboardContent(pasteboard, sourceAppBundleID: sourceAppBundleID, sourceAppName: sourceAppName)
    }

    #if DEBUG
        /// Pass a private pasteboard to test capture. The real clipboard is refused.
        func checkClipboardForTesting(on pasteboard: NSPasteboard? = nil) {
            checkClipboard(on: pasteboard?.name == .general ? nil : pasteboard)
        }

        func setPasteInFlightForTesting(_ inFlight: Bool) {
            isPasting = inFlight
        }
    #endif

    private func containsTransientTypes(_ pasteboard: NSPasteboard) -> Bool {
        guard let types = pasteboard.types else { return false }

        // Log TransientType for monitoring (no longer blocked, but worth tracking)
        if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) {
            let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
            logger.debug("TransientType seen from \(source) (allowed through)")
        }

        for ignored in ignoredTypes where types.contains(ignored) {
            logger.debug("Ignored concealed/auto-generated clipboard content")
            return true
        }
        return false
    }

    private func cleanupExpiredItems() {
        guard !isIsolatedAIQAMode else { return }
        let expireHours = SettingsModel.shared.autoExpireHours
        guard expireHours > 0 else { return }

        let cutoff = Date().addingTimeInterval(-Double(expireHours * 3600))
        let beforeCount = history.count
        var removedIDs: Set<UUID> = []

        // Remove expired items, but preserve pinned items
        history.removeAll { item in
            let shouldRemove = !isPinned(item) && item.timestamp < cutoff
            if shouldRemove {
                removedIDs.insert(item.id)
            }
            if shouldRemove, case .image = item.content {
                deleteImageAssets(id: item.id)
            }
            return shouldRemove
        }

        let afterCount = history.count
        if afterCount < beforeCount {
            mergeQueueIDs.subtract(removedIDs)
            saveHistory()
            logger.debug("Cleaned up \(beforeCount - afterCount) expired items")
        }
    }

    private func isExcludedApp(bundleID: String?, name: String?) -> Bool {
        guard let bundleID else { return false }

        if SettingsModel.shared.isAppExcluded(bundleID) {
            logger.debug("Skipping clipboard from excluded app: \(name ?? "unknown")")
            return true
        }

        if SettingsModel.shared.protectPasswords, ignoredBundleIDs.contains(bundleID) {
            logger.debug("Skipping clipboard from known password manager: \(bundleID)")
            return true
        }

        return false
    }

    /// Image file extensions for detecting image files copied from Finder
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "bmp", "tiff", "tif", "webp", "heic", "heif", "ico", "svg"
    ]

    /// Spreadsheet sources that often publish both image and text clipboard representations.
    /// For these apps, text is usually the expected default when a cell range is copied.
    private static let spreadsheetBundleIDs: Set<String> = [
        "com.microsoft.Excel",
        "com.apple.iWork.Numbers"
    ]

    private static let tabularTextTypes: [NSPasteboard.PasteboardType] = [
        NSPasteboard.PasteboardType("public.tab-separated-values-text"),
        NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text"),
        NSPasteboard.PasteboardType("public.comma-separated-values-text")
    ]

    private static let plainTextTypes: [NSPasteboard.PasteboardType] = [
        .string,
        NSPasteboard.PasteboardType("public.utf8-plain-text"),
        NSPasteboard.PasteboardType("public.utf16-plain-text"),
        NSPasteboard.PasteboardType("public.plain-text")
    ]

    private static let htmlTypes: [NSPasteboard.PasteboardType] = [
        .html,
        NSPasteboard.PasteboardType("NSHTMLPboardType")
    ]

    private static let rtfTypes: [NSPasteboard.PasteboardType] = [
        .rtf,
        NSPasteboard.PasteboardType("NSRTFPboardType")
    ]

    private static func normalizedNonEmptyText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : normalized
    }

    private static func decodeStringData(_ data: Data?) -> String? {
        guard let data else { return nil }
        let encodings: [String.Encoding] = [
            .utf8,
            .utf16,
            .utf16LittleEndian,
            .utf16BigEndian,
            .unicode
        ]
        for encoding in encodings {
            if let decoded = String(data: data, encoding: encoding),
               let normalized = normalizedNonEmptyText(decoded) {
                return normalized
            }
        }
        return nil
    }

    private static func plainText(from item: NSPasteboardItem, preferredTypes: [NSPasteboard.PasteboardType]) -> String? {
        for type in preferredTypes {
            if let text = normalizedNonEmptyText(item.string(forType: type)) {
                return text
            }
            if let decoded = decodeStringData(item.data(forType: type)) {
                return decoded
            }
        }

        guard let conformanceType = item.availableType(from: preferredTypes) else { return nil }
        if let text = normalizedNonEmptyText(item.string(forType: conformanceType)) {
            return text
        }
        return decodeStringData(item.data(forType: conformanceType))
    }

    private static func richText(from item: NSPasteboardItem) -> String? {
        for rtfType in rtfTypes {
            if let rtfData = item.data(forType: rtfType),
               let attributed = try? NSAttributedString(
                   data: rtfData,
                   options: [.documentType: NSAttributedString.DocumentType.rtf],
                   documentAttributes: nil
               ),
               let normalized = normalizedNonEmptyText(attributed.string) {
                return normalized
            }
        }

        for htmlType in htmlTypes {
            if let htmlData = item.data(forType: htmlType),
               let attributed = try? NSAttributedString(
                   data: htmlData,
                   options: [
                       .documentType: NSAttributedString.DocumentType.html,
                       .characterEncoding: String.Encoding.utf8.rawValue
                   ],
                   documentAttributes: nil
               ),
               let normalized = normalizedNonEmptyText(attributed.string) {
                return normalized
            }
        }

        return nil
    }

    private static func htmlString(from item: NSPasteboardItem) -> String? {
        for htmlType in htmlTypes {
            if let decoded = decodeStringData(item.data(forType: htmlType)) {
                return decoded
            }
        }
        return nil
    }

    private static func tabularTextFromHTML(_ html: String) -> String? {
        let lower = html.lowercased()
        let looksTabular = lower.contains("<table") ||
            ((lower.contains("<tr") || lower.contains("<tbody")) &&
                (lower.contains("<td") || lower.contains("<th")))
        guard looksTabular else { return nil }

        guard let rowRegex = try? NSRegularExpression(pattern: #"(?is)<tr\b[^>]*>(.*?)</tr>"#),
              let cellRegex = try? NSRegularExpression(pattern: #"(?is)<t[dh]\b[^>]*>(.*?)</t[dh]>"#)
        else { return nil }

        let htmlRange = NSRange(location: 0, length: html.utf16.count)
        let rowMatches = rowRegex.matches(in: html, options: [], range: htmlRange)
        guard !rowMatches.isEmpty else { return nil }

        var lines: [String] = []
        for rowMatch in rowMatches {
            guard rowMatch.numberOfRanges > 1,
                  let rowRange = Range(rowMatch.range(at: 1), in: html)
            else { continue }
            let rowHTML = String(html[rowRange])
            let rowNSRange = NSRange(location: 0, length: rowHTML.utf16.count)
            let cellMatches = cellRegex.matches(in: rowHTML, options: [], range: rowNSRange)

            // A blank cell stays as an empty column, so the cells after it do not shift.
            let rowCells = cellMatches.map { match -> String in
                guard match.numberOfRanges > 1,
                      let cellRange = Range(match.range(at: 1), in: rowHTML)
                else { return "" }
                let text = normalizedNonEmptyText(richText(fromHTMLFragment: String(rowHTML[cellRange]))) ?? ""
                return text
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                    .replacingOccurrences(of: "\t", with: " ")
            }

            if !rowCells.isEmpty {
                lines.append(rowCells.joined(separator: "\t"))
            }
        }

        // Keep what was copied around the table.
        var parts = [lines.joined(separator: "\n")]
        if let open = html.range(of: "<table", options: .caseInsensitive),
           let close = html.range(of: "</table>", options: [.caseInsensitive, .backwards]),
           open.lowerBound < close.lowerBound {
            parts.insert(surroundingText(String(html[..<open.lowerBound])), at: 0)
            parts.append(surroundingText(String(html[close.upperBound...])))
        }
        let result = parts.filter { !$0.isEmpty }.joined(separator: "\n")
        guard result.contains("\t") || result.contains("\n") else { return nil }
        return normalizedNonEmptyText(result)
    }

    private static func surroundingText(_ fragment: String) -> String {
        guard fragment.contains(where: { !$0.isWhitespace }) else { return "" }
        return (normalizedNonEmptyText(richText(fromHTMLFragment: fragment)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func richText(fromHTMLFragment fragment: String) -> String {
        let wrapped = "<span>\(fragment)</span>"
        guard let data = wrapped.data(using: .utf8),
              let attributed = try? NSAttributedString(
                  data: data,
                  options: [
                      .documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue
                  ],
                  documentAttributes: nil
              )
        else {
            return fragment
        }
        return attributed.string
    }

    private static func firstTabularHTMLText(from items: [NSPasteboardItem]) -> String? {
        for item in items {
            guard let html = htmlString(from: item),
                  let tabular = tabularTextFromHTML(html)
            else { continue }
            return tabular
        }
        return nil
    }

    private static func firstPlainText(
        from items: [NSPasteboardItem],
        preferredTypes: [NSPasteboard.PasteboardType]
    ) -> String? {
        for item in items {
            if let text = plainText(from: item, preferredTypes: preferredTypes) {
                return text
            }
        }
        return nil
    }

    /// Internal helper used by capture flow and regression tests.
    static func preferredTextForCapture(
        from pasteboardItems: [NSPasteboardItem],
        sourceAppBundleID: String?
    ) -> String? {
        guard !pasteboardItems.isEmpty else { return nil }

        if let tabularText = firstPlainText(from: pasteboardItems, preferredTypes: tabularTextTypes) {
            return tabularText
        }

        let multiItemTexts = pasteboardItems.compactMap { plainText(from: $0, preferredTypes: plainTextTypes) }

        // The app's own plain text keeps blank cells and the words around a table.
        // Read the table from the web markup only when there is no plain text.
        if multiItemTexts.isEmpty {
            return firstTabularHTMLText(from: pasteboardItems)
        }
        if multiItemTexts.count > 1 {
            return normalizedNonEmptyText(multiItemTexts.joined(separator: "\n"))
        }

        if let singleText = multiItemTexts.first,
           singleText.contains("\t") || singleText.contains("\n") {
            return singleText
        }

        if let sourceAppBundleID,
           spreadsheetBundleIDs.contains(sourceAppBundleID),
           let spreadsheetText = firstPlainText(from: pasteboardItems, preferredTypes: plainTextTypes) {
            return spreadsheetText
        }

        // A one-line table copy that also carries a picture is still text.
        if let singleText = multiItemTexts.first, firstTabularHTMLText(from: pasteboardItems) != nil {
            return singleText
        }

        return nil
    }

    private static func bestEffortText(from pasteboard: NSPasteboard) -> String? {
        for type in plainTextTypes {
            if let text = normalizedNonEmptyText(pasteboard.string(forType: type)) {
                return text
            }
            if let decoded = decodeStringData(pasteboard.data(forType: type)) {
                return decoded
            }
        }

        guard let items = pasteboard.pasteboardItems else { return nil }
        if let plainFromItems = firstPlainText(from: items, preferredTypes: plainTextTypes) {
            return plainFromItems
        }

        for item in items {
            if let rich = richText(from: item) {
                return rich
            }
        }

        return nil
    }

    private func addTextClipboardItem(
        _ text: String,
        sourceAppBundleID: String?,
        sourceAppName: String?
    ) {
        if !isTextWithinCaptureLimit(text) {
            logger.info("Skipped oversized text clipboard entry (\(text.utf8.count) bytes)")
            return
        }

        let processedString = processString(text)
        if !isTextWithinCaptureLimit(processedString) {
            logger.info("Skipped oversized processed clipboard entry (\(processedString.utf8.count) bytes)")
            return
        }
        if SettingsModel.shared.protectPasswords, Self.shouldSkipSensitiveTextCapture(processedString) {
            logger.info("Skipped password-like clipboard text")
            return
        }
        lastClipboardContent = processedString
        lastCopyTime = Date()
        addItem(ClipboardItem(
            content: .text(processedString),
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName
        ))
    }

    private func processClipboardContent(
        _ pasteboard: NSPasteboard, sourceAppBundleID: String?, sourceAppName: String?
    ) {
        // Check if this is a file copy from Finder — Finder puts the file ICON as TIFF
        // on the pasteboard, not the actual file content. Detect file URLs and load the
        // real image if it's an image file.
        if let fileURL = pasteboard.string(forType: .fileURL).flatMap({ URL(string: $0) }),
           fileURL.isFileURL,
           FileManager.default.fileExists(atPath: fileURL.path) {
            let ext = fileURL.pathExtension.lowercased()
            if Self.imageExtensions.contains(ext) {
                let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
                if !isImageDataWithinCaptureLimit(fileSize) {
                    logger.warning("Skipping oversized image file (\(fileSize / 1_000_000)MB): \(fileURL.lastPathComponent)")
                } else if let image = NSImage(contentsOf: fileURL) {
                    let size = image.size
                    logger.debug("Captured image file: \(fileURL.lastPathComponent) \(Int(size.width))×\(Int(size.height))")
                    lastClipboardContent = nil
                    lastCopyTime = nil
                    addItem(ClipboardItem(
                        content: .image(image),
                        sourceAppBundleID: sourceAppBundleID,
                        sourceAppName: sourceAppName
                    ))
                    return
                } else {
                    logger.warning("Failed to load image from file: \(fileURL.lastPathComponent)")
                }
                // Fall through to capture file path as text if image load failed
            }
            // Non-image file: fall through to capture file path as text
        }

        if let pasteboardItems = pasteboard.pasteboardItems,
           let preferredText = Self.preferredTextForCapture(
               from: pasteboardItems,
               sourceAppBundleID: sourceAppBundleID
           ) {
            addTextClipboardItem(
                preferredText,
                sourceAppBundleID: sourceAppBundleID,
                sourceAppName: sourceAppName
            )
            return
        }

        // Check for image data on pasteboard (e.g. "Copy Image" in browser)
        let hasImageType = pasteboard.types?.contains(where: {
            [.tiff, .png].contains($0)
        }) ?? false
        let isSpreadsheetSource = sourceAppBundleID.map { Self.spreadsheetBundleIDs.contains($0) } ?? false

        // Only use pasteboard image if there's no file URL (avoids capturing Finder icons)
        let hasFileURL = pasteboard.types?.contains(.fileURL) ?? false
        if hasImageType, !hasFileURL, let image = NSImage(pasteboard: pasteboard) {
            let imageBytes = image.tiffRepresentation?.count ?? 0
            if !isImageDataWithinCaptureLimit(imageBytes) {
                logger.warning("Skipping oversized image pasteboard item (\(imageBytes / 1_000_000)MB)")
                return
            }
            if isSpreadsheetSource {
                let typesSummary = pasteboard.types?.map(\.rawValue).joined(separator: ", ") ?? "unknown"
                logger.info("Spreadsheet clipboard fell back to image capture. Types: \(typesSummary)")
            }
            let size = image.size
            logger.debug("Captured image: \(Int(size.width))×\(Int(size.height))")
            lastClipboardContent = nil
            lastCopyTime = nil
            addItem(ClipboardItem(
                content: .image(image),
                sourceAppBundleID: sourceAppBundleID,
                sourceAppName: sourceAppName
            ))
        } else if let text = Self.bestEffortText(from: pasteboard) {
            addTextClipboardItem(
                text,
                sourceAppBundleID: sourceAppBundleID,
                sourceAppName: sourceAppName
            )
        } else {
            if isSpreadsheetSource {
                let typesSummary = pasteboard.types?.map(\.rawValue).joined(separator: ", ") ?? "unknown"
                logger.warning("Spreadsheet clipboard had no capturable text/image. Types: \(typesSummary)")
            }
            lastClipboardContent = nil
            lastCopyTime = nil
        }
    }

    private func isTextWithinCaptureLimit(_ text: String) -> Bool {
        let limit = SettingsModel.shared.maxCaptureTextBytes
        guard limit > 0 else { return true }
        return text.utf8.count <= limit
    }

    private func isImageDataWithinCaptureLimit(_ bytes: Int) -> Bool {
        let limit = SettingsModel.shared.maxCaptureImageBytes
        guard limit > 0 else { return true }
        return bytes <= limit
    }

    func ignoreNextCopy() {
        ignoreNextCapture = true
    }

    func pauseCapture(minutes: Int) {
        guard minutes > 0 else {
            capturePausedUntil = nil
            lastCapturePauseRemainingSecond = nil
            capturePauseDisplayTick += 1
            return
        }
        capturePausedUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        lastCapturePauseRemainingSecond = nil
        refreshCapturePauseDisplayTick()
    }

    func resumeCapture() {
        capturePausedUntil = nil
        lastCapturePauseRemainingSecond = nil
        capturePauseDisplayTick += 1
    }

    @discardableResult
    func refreshCapturePauseDisplayTick(now: Date = Date()) -> Bool {
        guard let capturePausedUntil else {
            lastCapturePauseRemainingSecond = nil
            return false
        }
        guard now < capturePausedUntil else {
            self.capturePausedUntil = nil
            lastCapturePauseRemainingSecond = nil
            capturePauseDisplayTick += 1
            return true
        }
        let remaining = max(0, Int(capturePausedUntil.timeIntervalSince(now)))
        guard remaining != lastCapturePauseRemainingSecond else { return false }
        lastCapturePauseRemainingSecond = remaining
        capturePauseDisplayTick += 1
        return true
    }

    func importCapturedImage(
        _ image: NSImage,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        ocrText: String? = nil
    ) throws {
        let imageBytes = pngData(for: image)?.count ?? image.tiffRepresentation?.count ?? 0
        guard isImageDataWithinCaptureLimit(imageBytes) else {
            logger.warning("Skipping captured image over limit (\(imageBytes / 1_000_000)MB)")
            throw CaptureImportError.imageTooLarge
        }

        let item = ClipboardItem(
            content: .image(image),
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName ?? Self.captureSourceAppName,
            ocrText: normalizedOCRText(ocrText)
        )
        addItem(item)
        if persistenceEnabled, !usesIsolatedStorage {
            copyWithoutPaste(item: item, notifyUser: true, fromCapture: true)
        }
    }

    func importCapturedText(
        _ text: String,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil
    ) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureImportError.emptyText
        }

        let processedString = processString(trimmed)
        guard isTextWithinCaptureLimit(processedString) else {
            logger.info("Skipped oversized captured text (\(processedString.utf8.count) bytes)")
            throw CaptureImportError.textTooLarge
        }

        let item = ClipboardItem(
            content: .text(processedString),
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName ?? Self.captureSourceAppName
        )
        addItem(item)
        if persistenceEnabled, !usesIsolatedStorage {
            copyWithoutPaste(item: item, notifyUser: true, fromCapture: true)
        }
    }

    private func normalizedOCRText(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard isTextWithinCaptureLimit(trimmed) else {
            logger.info("Skipped oversized OCR sidecar text (\(trimmed.utf8.count) bytes)")
            return nil
        }
        return trimmed
    }

    private func processString(_ string: String) -> String {
        guard licenseService?.isPro == true else {
            return string
        }
        let processed = ClipboardRulesManager.shared.process(string)
        if processed != string {
            logger.debug("Applied clipboard rules to content")
        }
        return processed
    }

    private func addItem(_ item: ClipboardItem) {
        let hash = item.contentHash
        // Don't add duplicates at the top
        if let first = history.first, first.contentHash == hash {
            return
        }

        let countBefore = history.count
        var item = item

        // Copying the same thing again moves it to the top. The customer's title, tags,
        // collection, note and pin stay with it.
        let replaced = history.filter { $0.contentHash == hash }
        for old in replaced.reversed() {
            item = item.keepingDetails(of: old)
        }
        let replacedIDs = Set(replaced.map(\.id))
        history.removeAll { replacedIDs.contains($0.id) }

        // Add to front
        history.insert(item, at: 0)
        moveReferences(from: replacedIDs, to: item)

        // Build-by-copying: while recording, this genuine external copy also
        // joins the paste stack in order.
        recordCapturedItemToStackIfNeeded(item)

        // Trim to current tier limit, cleaning up thumbnails for removed items.
        enforceHistoryLimitIfNeeded(saveAfterTrim: false, countBefore: countBefore)
        saveHistory()
        if !replacedIDs.isEmpty {
            savePasteStack()
            // The new copy has its own picture file now.
            if case .image = item.content, originalImageExists(for: item.id) {
                replacedIDs.forEach(deleteImageAssets)
            }
        }

        #if ENABLE_SYNC
            if persistenceEnabled, !usesIsolatedStorage, let content = sharedContent(for: item) {
                // Queue the new item for iCloud sync (full-res for images, not RAM thumbnails)
                let shared = SharedClipboardItem(
                    id: item.id,
                    content: content,
                    timestamp: item.timestamp,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    pasteCount: item.pasteCount,
                    note: item.note,
                    modificationDate: item.modificationDate
                )
                SyncCoordinator.shared.queueItemForSync(shared)
            }
        #endif

        let currentCount = history.count
        logger.debug("Added clipboard item, history count: \(currentCount)")
    }

    /// Points pins, the paste stack and the merge queue at the clip that replaced `oldIDs`.
    private func moveReferences(from oldIDs: Set<UUID>, to item: ClipboardItem) {
        guard !oldIDs.isEmpty else { return }
        func moved(_ items: [ClipboardItem], keepingRepeats: Bool) -> [ClipboardItem] {
            var placed = false
            return items.compactMap { existing in
                guard oldIDs.contains(existing.id) else { return existing }
                defer { placed = true }
                return placed && !keepingRepeats ? nil : item
            }
        }
        pinnedItems = moved(pinnedItems, keepingRepeats: false)
        pasteStack = moved(pasteStack, keepingRepeats: true)
        if !mergeQueueIDs.isDisjoint(with: oldIDs) {
            mergeQueueIDs.subtract(oldIDs)
            mergeQueueIDs.insert(item.id)
        }
    }

    @discardableResult
    func paste(item: ClipboardItem) -> Bool {
        paste(item: item, dismissPopover: true, reopenPopoverAfterPaste: false)
    }

    @discardableResult
    func pasteFromHistory(item: ClipboardItem) -> Bool {
        paste(
            item: item,
            dismissPopover: true,
            reopenPopoverAfterPaste: SettingsModel.shared.keepPasteStackOpenBetweenPastes
        )
    }

    @discardableResult
    private func paste(item: ClipboardItem, dismissPopover: Bool, reopenPopoverAfterPaste: Bool) -> Bool {
        guard !isIsolatedAIQAMode else { return false }
        // The last paste is still on its way. Writing now would replace its text before it lands.
        guard !isPasting else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let didWrite: Bool = switch item.content {
        case let .text(string):
            pasteboard.setString(string, forType: .string)
        case .image:
            if let image = fullResolutionImage(for: item),
               let tiffData = image.tiffRepresentation {
                pasteboard.setData(tiffData, forType: .tiff)
            } else {
                false
            }
        }
        guard didWrite else { return false }
        selfWriteChangeCount = pasteboard.changeCount

        // Move to front and increment paste count
        if let index = history.firstIndex(where: { $0.id == item.id }) {
            var updatedItem = history.remove(at: index)
            updatedItem.pasteCount += 1
            history.insert(updatedItem, at: 0)
            saveHistory()
        }

        if dismissPopover {
            dismissAndPaste(
                reopenPopoverAfterPaste: reopenPopoverAfterPaste,
                hideBeforePaste: !reopenPopoverAfterPaste
            )
        }
        return true
    }

    /// Paste most recent item as plain text (for global shortcut)
    func pasteAsPlainText() {
        guard let item = history.first else { return }
        pasteAsPlainText(item: item)
    }

    /// Paste item as plain text (strips formatting) — Pro only
    @discardableResult
    func pasteAsPlainText(item: ClipboardItem) -> Bool {
        pasteAsPlainText(item: item, reopenPopoverAfterPaste: false)
    }

    @discardableResult
    private func pasteAsPlainText(item: ClipboardItem, reopenPopoverAfterPaste: Bool) -> Bool {
        guard !isIsolatedAIQAMode else { return false }
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.plainTextPaste, licenseService: ls)
            }
            return false
        }
        guard case let .text(string) = item.content else { return false }
        // The last paste is still on its way. Writing now would replace its text before it lands.
        guard !isPasting else { return false }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(string, forType: .string) else { return false }
        selfWriteChangeCount = pasteboard.changeCount

        // Move to front and increment paste count
        if let index = history.firstIndex(where: { $0.id == item.id }) {
            var updatedItem = history.remove(at: index)
            updatedItem.pasteCount += 1
            history.insert(updatedItem, at: 0)
            saveHistory()
        }

        dismissAndPaste(
            reopenPopoverAfterPaste: reopenPopoverAfterPaste,
            hideBeforePaste: !reopenPopoverAfterPaste
        )
        return true
    }

    /// Smart paste: auto-selects paste behavior based on content type — Pro only
    /// - Code → plain text (preserves indentation, strips rich formatting)
    /// - URL → cleaned URL with tracking params stripped
    /// - Everything else → standard paste
    @discardableResult
    func pasteSmartMode(item: ClipboardItem) -> Bool {
        pasteSmartMode(item: item, reopenPopoverAfterPaste: false)
    }

    @discardableResult
    private func pasteSmartMode(item: ClipboardItem, reopenPopoverAfterPaste: Bool) -> Bool {
        guard !isIsolatedAIQAMode else { return false }
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.smartPaste, licenseService: ls)
            }
            return false
        }
        if item.isCode {
            return pasteAsPlainText(item: item, reopenPopoverAfterPaste: reopenPopoverAfterPaste)
        } else if item.isURL, case let .text(urlString) = item.content {
            guard !isPasting else { return false }
            let cleaned = ClipboardItem.stripTrackingParams(from: urlString)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setString(cleaned, forType: .string) else { return false }
            selfWriteChangeCount = pasteboard.changeCount

            if let index = history.firstIndex(where: { $0.id == item.id }) {
                var updatedItem = history.remove(at: index)
                updatedItem.pasteCount += 1
                history.insert(updatedItem, at: 0)
                saveHistory()
            }

            dismissAndPaste(
                reopenPopoverAfterPaste: reopenPopoverAfterPaste,
                hideBeforePaste: !reopenPopoverAfterPaste
            )
            return true
        } else {
            return paste(item: item, dismissPopover: true, reopenPopoverAfterPaste: reopenPopoverAfterPaste)
        }
    }

    /// Paste using the user's default paste mode preference
    func pasteWithDefaultMode(item: ClipboardItem) {
        guard licenseService?.isPro == true else {
            paste(item: item)
            return
        }
        switch SettingsModel.shared.defaultPasteMode {
        case .standard:
            paste(item: item)
        case .plain:
            pasteAsPlainText(item: item)
        case .smart:
            pasteSmartMode(item: item)
        }
    }

    /// Paste item with a text transformation applied — Pro only
    func pasteWithTransform(item: ClipboardItem, transform: TextTransform) {
        guard !isIsolatedAIQAMode else { return }
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.textTransforms, licenseService: ls)
            }
            return
        }
        guard case let .text(string) = item.content else { return }
        guard !isPasting else { return }

        let transformed = transform.apply(to: string)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(transformed, forType: .string) else { return }
        selfWriteChangeCount = pasteboard.changeCount
        let swcT = selfWriteChangeCount
        logger.info("pasteWithTransform: \(transform.rawValue), selfWriteChangeCount=\(swcT)")

        // Move to front and increment paste count
        if let index = history.firstIndex(where: { $0.id == item.id }) {
            var updatedItem = history.remove(at: index)
            updatedItem.pasteCount += 1
            history.insert(updatedItem, at: 0)
            saveHistory()
        }

        dismissAndPaste()
    }

    /// Paste an expanded snippet to the active application — Pro only
    func pasteSnippet(_ snippet: Snippet, values: [String: String] = [:]) {
        guard !isIsolatedAIQAMode else { return }
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
            }
            return
        }
        guard !isPasting else { return }
        guard let resolvedValues = valuesForSnippet(snippet, providedValues: values) else { return }
        let expanded = SnippetManager.shared.expand(snippet: snippet, values: resolvedValues)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(expanded, forType: .string)
        selfWriteChangeCount = pasteboard.changeCount

        SnippetManager.shared.incrementUseCount(for: snippet)

        dismissAndPaste()
    }

    private func valuesForSnippet(_ snippet: Snippet, providedValues: [String: String]) -> [String: String]? {
        let placeholders = SnippetManager.shared.userPlaceholders(in: snippet)
        guard !placeholders.isEmpty else { return providedValues }
        let missingPlaceholders = placeholders.filter { providedValues[$0] == nil }
        guard !missingPlaceholders.isEmpty else { return providedValues }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        var fields: [String: NSTextField] = [:]
        for placeholder in missingPlaceholders {
            let label = NSTextField(labelWithString: placeholder)
            label.textColor = .labelColor
            let field = NSTextField(string: "")
            field.placeholderString = placeholder
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true

            let row = NSStackView(views: [label, field])
            row.orientation = .horizontal
            row.spacing = 8
            label.widthAnchor.constraint(equalToConstant: 90).isActive = true
            stack.addArrangedSubview(row)
            fields[placeholder] = field
        }

        let alert = NSAlert()
        alert.messageText = "Fill Snippet Placeholders"
        alert.informativeText = "Enter values before pasting \(snippet.name)."
        alert.alertStyle = .informational
        alert.accessoryView = stack
        alert.addButton(withTitle: "Paste")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        var resolved = providedValues
        for placeholder in missingPlaceholders {
            resolved[placeholder] = fields[placeholder]?.stringValue ?? ""
        }
        return resolved
    }

    // MARK: - Paste Stack

    /// Add an item to the paste stack (FIFO queue) — Pro only
    func addToPasteStack(_ item: ClipboardItem) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.pasteStack, licenseService: ls)
            }
            return
        }
        appendToPasteStack(item)
        SettingsModel.shared.pasteSound.play()
        savePasteStack()
    }

    /// Shared queue-append: honor the collapse-duplicates setting and the cap.
    /// Used by both the manual "Add to Paste Stack" action and the recording
    /// hook so they never diverge.
    private func appendToPasteStack(_ item: ClipboardItem) {
        if SettingsModel.shared.collapseDuplicatePasteStackItems {
            pasteStack.removeAll { $0.contentHash == item.contentHash }
        }
        pasteStack.append(item)
        if pasteStack.count > Self.pasteStackCap {
            pasteStack.removeFirst(pasteStack.count - Self.pasteStackCap)
        }
    }

    /// Turn build-by-copying on/off. Pro-gated; enabling shows the upsell for
    /// Basic users instead of silently doing nothing.
    func setStackRecording(_ on: Bool) {
        guard licenseService?.isPro == true else {
            if on, let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.pasteStack, licenseService: ls)
            }
            isRecordingStack = false
            return
        }
        isRecordingStack = on
    }

    /// Called from the capture path (`addItem`) for genuine external copies —
    /// self-writes are already suppressed upstream in `checkClipboard` before
    /// `addItem` runs, so a paste from the stack never feeds itself back in.
    /// Internal (not private) so the recording behavior can be tested directly.
    func recordCapturedItemToStackIfNeeded(_ item: ClipboardItem) {
        guard isRecordingStack, licenseService?.isPro == true else { return }
        appendToPasteStack(item)
        savePasteStack()
    }

    /// Paste the next item from the stack (FIFO or LIFO based on settings) — Pro only
    func pasteFromStack() {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.pasteStack, licenseService: ls)
            }
            return
        }
        guard !SettingsModel.shared.pausePasteStackConsumption else { return }
        guard !pasteStack.isEmpty else { return }
        let index = SettingsModel.shared.pasteStackReversed ? (pasteStack.count - 1) : 0
        pasteFromStack(at: index)
    }

    func pasteFromStackItem(id: UUID) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.pasteStack, licenseService: ls)
            }
            return
        }
        guard !SettingsModel.shared.pausePasteStackConsumption else { return }
        guard let index = pasteStack.firstIndex(where: { $0.id == id }) else { return }
        pasteFromStack(at: index)
    }

    private func pasteFromStack(at index: Int) {
        guard index >= 0, index < pasteStack.count else { return }
        let item = pasteStack[index]
        let remainingCountAfterPaste = pasteStack.count - 1

        let shouldReopenAfterPaste = SettingsModel.shared.keepPasteStackOpenBetweenPastes &&
            (remainingCountAfterPaste > 0 || !SettingsModel.shared.autoClosePasteStackWhenEmpty)
        let mode = resolvedPasteModeForForegroundApp()
        let didWrite: Bool = switch mode {
        case .standard:
            paste(item: item, dismissPopover: true, reopenPopoverAfterPaste: shouldReopenAfterPaste)
        case .plain:
            pasteAsPlainText(item: item, reopenPopoverAfterPaste: shouldReopenAfterPaste)
        case .smart:
            pasteSmartMode(item: item, reopenPopoverAfterPaste: shouldReopenAfterPaste)
        }

        guard didWrite else { return }
        if let currentIndex = pasteStack.firstIndex(where: { $0.id == item.id }) {
            pasteStack.remove(at: currentIndex)
        }
        lastPastedFromStack = item
        savePasteStack()
    }

    func undoLastPasteFromStack() {
        guard let item = lastPastedFromStack else { return }
        if SettingsModel.shared.pasteStackReversed {
            pasteStack.append(item)
        } else {
            pasteStack.insert(item, at: 0)
        }
        lastPastedFromStack = nil
        savePasteStack()
    }

    func movePasteStackItems(from source: IndexSet, to destination: Int) {
        pasteStack.move(fromOffsets: source, toOffset: destination)
        savePasteStack()
    }

    func movePasteStackItemUp(id: UUID) {
        guard let index = pasteStack.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let item = pasteStack.remove(at: index)
        pasteStack.insert(item, at: index - 1)
        savePasteStack()
    }

    func movePasteStackItemDown(id: UUID) {
        guard let index = pasteStack.firstIndex(where: { $0.id == id }), index < (pasteStack.count - 1) else { return }
        let item = pasteStack.remove(at: index)
        pasteStack.insert(item, at: index + 1)
        savePasteStack()
    }

    func movePasteStackItemToTop(id: UUID) {
        guard let index = pasteStack.firstIndex(where: { $0.id == id }) else { return }
        let item = pasteStack.remove(at: index)
        if SettingsModel.shared.pasteStackReversed {
            pasteStack.append(item)
        } else {
            pasteStack.insert(item, at: 0)
        }
        savePasteStack()
    }

    func removeFromPasteStack(id: UUID) {
        pasteStack.removeAll { $0.id == id }
        savePasteStack()
    }

    /// Clear all items from the paste stack
    func clearPasteStack() {
        pasteStack.removeAll()
        lastPastedFromStack = nil
        savePasteStack()
    }

    /// Gets history out of the Cmd+V target path, then simulates paste.
    private func dismissAndPaste(reopenPopoverAfterPaste: Bool = false, hideBeforePaste: Bool = true) {
        guard !isPasting else {
            logger.debug("Paste already in flight — skipping duplicate")
            return
        }
        isPasting = true
        NotificationCenter.default.post(
            name: .dismissForPaste,
            object: hideBeforePaste ? PasteDismissBehavior.hide : PasteDismissBehavior.keepVisible
        )
        #if APP_STORE
            // Manual paste needs the destination to stay focused, even when history is pinned.
            showCopiedNotification()
            recordPositiveUserAction()
            isPasting = false
        #else
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                let didPaste = self.simulatePaste()
                if didPaste {
                    SettingsModel.shared.pasteSound.play()
                    self.recordPositiveUserAction()
                }
                if didPaste && reopenPopoverAfterPaste {
                    NotificationCenter.default.post(name: .reopenHistoryAfterPaste, object: nil)
                }
                self.isPasting = false
            }
        #endif
    }

    #if APP_STORE
        /// Show a brief "Copied to clipboard" notification for App Store builds
        /// where paste simulation (CGEvent) is not available in the sandbox.
        private func showCopiedNotification() {
            logger.debug("App Store mode: copied to clipboard, user must paste manually")
            // Request notification permission on first use, then deliver
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                let content = UNMutableNotificationContent()
                content.title = "Copied to Clipboard"
                content.body = "Press \u{2318}V to paste"
                let request = UNNotificationRequest(
                    identifier: "com.saneclip.copied.\(UUID().uuidString)",
                    content: content,
                    trigger: nil
                )
                center.add(request)
            }
        }
    #else
        /// Whether accessibility permission alert is currently showing (prevents duplicates)
        private var isShowingPermissionAlert = false

        @discardableResult
        func triggerPasteFromExternalRequest() -> Bool {
            simulatePaste()
        }

        @discardableResult
        private func simulatePaste() -> Bool {
            guard isAccessibilityTrusted() else {
                logger.error("Accessibility permission not granted — paste blocked")
                guard !isShowingPermissionAlert else { return false }
                guard Self.shouldShowAccessibilityPrompt(
                    now: Date(),
                    suppressedUntil: suppressPermissionPromptUntil
                ) else {
                    logger.debug("Accessibility alert suppressed after manual fallback")
                    return false
                }
                isShowingPermissionAlert = true
                // Dispatch to escape the async Task context — runModal() needs its own run loop
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let action = showAccessibilityAlert()
                    handleAccessibilityAlertAction(action)
                    isShowingPermissionAlert = false
                }
                return false
            }

            guard let source = CGEventSource(stateID: .hidSystemState) else {
                logger.error("Failed to create CGEventSource for paste simulation")
                return false
            }

            guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
            else {
                logger.error("Failed to create CGEvent for paste simulation")
                return false
            }

            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand

            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
            return true
        }

        private enum AccessibilityAlertAction {
            case openAccess
            case retry
            case manual
        }

        nonisolated static func shouldShowAccessibilityPrompt(now: Date, suppressedUntil: Date?) -> Bool {
            guard let suppressedUntil else { return true }
            return now >= suppressedUntil
        }

        private func isAccessibilityTrusted(promptSystemIfMissing: Bool = false) -> Bool {
            if promptSystemIfMissing {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                return AXIsProcessTrustedWithOptions(options)
            }
            return AXIsProcessTrusted()
        }

        private func openAccessibilitySettings() {
            SaneSystemSettingsDestination.accessibility.open()
        }

        private func handleAccessibilityAlertAction(_ action: AccessibilityAlertAction) {
            switch action {
            case .openAccess:
                suppressPermissionPromptUntil = Date().addingTimeInterval(10)
                openAccessibilitySettings()
            case .retry:
                if isAccessibilityTrusted(promptSystemIfMissing: true) || isAccessibilityTrusted() {
                    _ = simulatePaste()
                } else {
                    suppressPermissionPromptUntil = Date().addingTimeInterval(5)
                }
            case .manual:
                suppressPermissionPromptUntil = Date().addingTimeInterval(permissionPromptCooldown)
            }
        }

        /// Show a standalone NSAlert for accessibility permission.
        /// Works even when the panel isn't visible (e.g. quick-paste hotkeys).
        private func showAccessibilityAlert() -> AccessibilityAlertAction {
            let alert = NSAlert()
            alert.messageText = Self.accessibilityAlertTitle
            alert.informativeText = Self.accessibilityAlertMessage
            alert.addButton(withTitle: Self.accessibilityOpenButtonTitle)
            alert.addButton(withTitle: Self.accessibilityRetryButtonTitle)
            alert.addButton(withTitle: Self.accessibilityManualButtonTitle)
            alert.alertStyle = .warning

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                return .openAccess
            case .alertSecondButtonReturn:
                return .retry
            default:
                return .manual
            }
        }
    #endif

    func delete(item: ClipboardItem) {
        // Clean up thumbnail file if this is an image item
        if case .image = item.content {
            deleteImageAssets(id: item.id)
        }

        history.removeAll { $0.id == item.id }
        pinnedItems.removeAll { $0.id == item.id }
        pasteStack.removeAll { $0.id == item.id }
        mergeQueueIDs.remove(item.id)
        saveHistory()
        savePasteStack()

        #if ENABLE_SYNC
            if !isIsolatedAIQAMode {
                SyncCoordinator.shared.queueDeleteForSync(itemID: item.id)
            }
        #endif
    }

    // MARK: - Sync Support

    /// True from the moment sync is turned on until this Mac's clips have all been uploaded.
    @ObservationIgnored var isFirstSyncUploadPending: @MainActor () -> Bool = {
        #if ENABLE_SYNC
            SyncCoordinator.shared.isFirstUploadPending
        #else
            false
        #endif
    }

    /// Clips waiting to be uploaded. Trimming one of these would lose it on every device.
    @ObservationIgnored var pendingSyncUploadIDs: @MainActor () -> Set<UUID> = {
        #if ENABLE_SYNC
            SyncCoordinator.shared.pendingUploadItemIDs
        #else
            []
        #endif
    }

    #if ENABLE_SYNC
        private func queueItemUpdateForSync(_ item: ClipboardItem) {
            guard !isIsolatedAIQAMode, let content = sharedContent(for: item) else { return }
            SyncCoordinator.shared.queueItemForSync(
                SharedClipboardItem(
                    id: item.id,
                    content: content,
                    timestamp: item.timestamp,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    pasteCount: item.pasteCount,
                    note: item.note,
                    modificationDate: item.modificationDate
                )
            )
        }

        private func queueDeletesForSync(_ ids: Set<UUID>) {
            guard !isIsolatedAIQAMode else { return }
            for id in ids {
                SyncCoordinator.shared.queueDeleteForSync(itemID: id)
            }
        }

        /// Applies a newer copy received from iCloud to an existing clip. A local edit
        /// waiting to upload wins; the sync conflict path decides that case.
        func mergeSyncedItem(_ item: ClipboardItem) {
            guard !isIsolatedAIQAMode else { return }
            guard let index = history.firstIndex(where: { $0.id == item.id }) else {
                insertSyncedItem(item)
                return
            }
            guard !pendingSyncUploadIDs().contains(item.id) else { return }
            let local = history[index]
            guard item.syncVersionDate > local.syncVersionDate else { return }

            // Only text can be edited. A synced picture may be a smaller copy, so keep this Mac's own.
            let keepsPicture = if case .image = local.content { true } else { false }
            let merged = ClipboardItem(
                id: local.id,
                content: keepsPicture ? local.content : item.content,
                timestamp: item.timestamp,
                sourceAppBundleID: item.sourceAppBundleID,
                sourceAppName: item.sourceAppName,
                pasteCount: item.pasteCount,
                title: local.title,
                tags: local.tags,
                collection: local.collection,
                // Notes and picture text are never sent to iCloud, so the incoming copy has none.
                note: local.note,
                ocrText: local.ocrText,
                modificationDate: item.modificationDate
            )
            history[index] = merged
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == item.id }) {
                pinnedItems[pinnedIndex] = merged
            }
            if let stackIndex = pasteStack.firstIndex(where: { $0.id == item.id }) {
                pasteStack[stackIndex] = merged
                savePasteStack()
            }
            saveHistory()
            logger.debug("Merged synced item: \(item.id)")
        }

        /// Insert an item received from iCloud sync (no re-sync trigger)
        func insertSyncedItem(_ item: ClipboardItem) {
            guard !isIsolatedAIQAMode else { return }
            // Don't add duplicates
            guard !history.contains(where: { $0.id == item.id }) else { return }
            // By date, so an older clip from another device never sits above this Mac's newer ones.
            let countBefore = history.count
            let position = history.lastIndex { $0.timestamp >= item.timestamp }.map { $0 + 1 } ?? 0
            history.insert(item, at: position)

            // This Mac's own clips are not in iCloud until the first upload ends.
            // Same pin and paste-stack rescue as a local trim. Deleting a pinned
            // image's files here makes the next save replace the original with
            // the in-memory thumbnail.
            if !isFirstSyncUploadPending() {
                enforceHistoryLimitIfNeeded(saveAfterTrim: false, countBefore: countBefore)
            }

            saveHistory()
            logger.debug("Inserted synced item: \(item.id)")
        }

        /// Delete an item received from iCloud sync (no re-sync trigger)
        func deleteSyncedItem(_ itemID: UUID) {
            guard !isIsolatedAIQAMode else { return }
            // Clean up thumbnail if it's an image item
            if let item = history.first(where: { $0.id == itemID }),
               case .image = item.content {
                deleteImageAssets(id: itemID)
            }
            history.removeAll { $0.id == itemID }
            pinnedItems.removeAll { $0.id == itemID }
            mergeQueueIDs.remove(itemID)
            saveHistory()
            logger.debug("Deleted synced item: \(itemID)")
        }
    #endif

    func smartClearPlan(matching ids: Set<UUID>? = nil) -> HistoryClearPlan {
        let pinnedIDs = Set(pinnedItems.map(\.id))
        var seen: Set<UUID> = []
        var protectedCount = 0
        var removableIDs: Set<UUID> = []
        var matchedCount = 0

        for item in pinnedItems + history {
            guard ids?.contains(item.id) ?? true else { continue }
            guard seen.insert(item.id).inserted else { continue }
            matchedCount += 1
            if Self.isProtectedFromSmartClear(item: item, isPinned: pinnedIDs.contains(item.id)) {
                protectedCount += 1
            } else {
                removableIDs.insert(item.id)
            }
        }

        return HistoryClearPlan(
            matchedCount: matchedCount,
            protectedCount: protectedCount,
            removableIDs: removableIDs
        )
    }

    @discardableResult
    func clearSmartHistory(matching ids: Set<UUID>? = nil) -> HistoryClearPlan {
        let plan = smartClearPlan(matching: ids)
        _ = removeHistoryItems(withIDs: plan.removableIDs)
        return plan
    }

    /// Clips that Clear History would delete.
    var clearableClipCount: Int {
        let pinnedIDs = Set(pinnedItems.map(\.id))
        return history.count { !pinnedIDs.contains($0.id) }
    }

    @discardableResult
    func clearHistory() -> Int {
        let pinnedIDs = Set(pinnedItems.map(\.id))
        let removedIDs = Set(history.filter { !pinnedIDs.contains($0.id) }.map(\.id))

        for item in history where removedIDs.contains(item.id) {
            if case .image = item.content {
                deleteImageAssets(id: item.id)
            }
        }

        history.removeAll { !pinnedIDs.contains($0.id) }
        pasteStack.removeAll()
        mergeQueueIDs.subtract(removedIDs)
        lastPastedFromStack = nil
        saveHistory()
        savePasteStack()
        #if ENABLE_SYNC
            queueDeletesForSync(removedIDs)
        #endif
        return removedIDs.count
    }

    @discardableResult
    func removeHistoryItems(withIDs ids: Set<UUID>) -> Int {
        guard !ids.isEmpty else { return 0 }

        var seen: Set<UUID> = []
        for item in pinnedItems + history where ids.contains(item.id) {
            guard seen.insert(item.id).inserted else { continue }
            if case .image = item.content {
                deleteImageAssets(id: item.id)
            }
        }

        history.removeAll { ids.contains($0.id) }
        pinnedItems.removeAll { ids.contains($0.id) }
        pasteStack.removeAll { ids.contains($0.id) }
        mergeQueueIDs.subtract(ids)
        if let lastPastedFromStack, ids.contains(lastPastedFromStack.id) {
            self.lastPastedFromStack = nil
        }

        saveHistory()
        savePasteStack()
        #if ENABLE_SYNC
            queueDeletesForSync(ids)
        #endif
        return ids.count
    }

    func pasteItemAt(index: Int) {
        guard index < history.count else { return }
        paste(item: history[index])
    }

    func togglePin(item: ClipboardItem) {
        if pinnedItems.contains(where: { $0.id == item.id }) {
            pinnedItems.removeAll { $0.id == item.id }
        } else {
            pinnedItems.insert(item, at: 0)
        }
        saveHistory()
    }

    /// Copy generated text without pasting or changing history.
    @discardableResult
    func copyTextWithoutPaste(
        _ text: String,
        notifyUser: Bool = false,
        pasteboard requestedBoard: NSPasteboard? = nil
    ) -> Bool {
        guard !text.isEmpty else { return false }
        let pasteboard: NSPasteboard
        if isIsolatedAIQAMode {
            pasteboard = requestedBoard ?? NSPasteboard(name: .init("com.saneclip.isolated-ai-qa"))
            guard pasteboard.name != .general else { return false }
            _ = pasteboard.prepareForNewContents(with: .currentHostOnly)
        } else {
            if ClipPreferences.isTestHost, requestedBoard == nil || requestedBoard?.name == .general { return false }
            pasteboard = requestedBoard ?? .general
            pasteboard.clearContents()
        }
        guard pasteboard.setString(text, forType: .string) else { return false }
        selfWriteChangeCount = pasteboard.changeCount

        if !isIsolatedAIQAMode {
            SettingsModel.shared.pasteSound.play()
            #if APP_STORE
                if notifyUser {
                    showCopiedNotification()
                }
            #endif
        }

        return true
    }

    /// Copy item to clipboard without triggering paste (Cmd+V)
    func copyWithoutPaste(item: ClipboardItem, notifyUser: Bool = false, fromCapture: Bool = false) {
        guard !isIsolatedAIQAMode else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.content {
        case let .text(string):
            guard pasteboard.setString(string, forType: .string) else { return }
        case .image:
            guard let image = fullResolutionImage(for: item),
                  let tiffData = image.tiffRepresentation,
                  pasteboard.setData(tiffData, forType: .tiff) else { return }
        }
        selfWriteChangeCount = pasteboard.changeCount

        SettingsModel.shared.pasteSound.play()
        #if APP_STORE
            if notifyUser {
                showCopiedNotification()
            }
        #endif

        logger.debug("Copied item to clipboard (no paste)")
    }

    func copyOCRTextWithoutPaste(item: ClipboardItem, notifyUser: Bool = false) {
        guard !isIsolatedAIQAMode else { return }
        guard let ocrText = item.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ocrText.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(ocrText, forType: .string) else { return }
        selfWriteChangeCount = pasteboard.changeCount

        SettingsModel.shared.pasteSound.play()
        #if APP_STORE
            if notifyUser {
                showCopiedNotification()
            }
        #endif

        logger.debug("Copied OCR text to clipboard (no paste)")
    }

    func exportImageAsPNG(item: ClipboardItem) {
        guard case .image = item.content,
              let image = fullResolutionImage(for: item),
              let data = pngData(for: image) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.exportFilename(
            from: item.displayTitle,
            fallback: "SaneClip Capture",
            fileExtension: "png"
        )

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            logger.error("Failed to export image: \(error.localizedDescription)")
        }
    }

    nonisolated static func exportFilename(from title: String, fallback: String, fileExtension: String) -> String {
        let cleanName = title == "[Image]" ? fallback : title
        let sanitized = String(
            cleanName.prefix(64)
                .replacingOccurrences(of: "[^a-zA-Z0-9 _\\-]", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return "\(sanitized.isEmpty ? fallback : sanitized).\(fileExtension)"
    }

    /// Update an item's text content (for edit functionality)
    func updateItemContent(id: UUID, newContent: String) {
        guard !newContent.isEmpty else { return }

        if let index = history.firstIndex(where: { $0.id == id }) {
            let existing = history[index]
            let updatedItem = ClipboardItem(
                id: existing.id,
                content: .text(newContent),
                timestamp: existing.timestamp,
                sourceAppBundleID: existing.sourceAppBundleID,
                sourceAppName: existing.sourceAppName,
                pasteCount: existing.pasteCount,
                title: existing.title,
                tags: existing.tags,
                collection: existing.collection,
                note: existing.note,
                ocrText: existing.ocrText,
                modificationDate: Date()
            )
            history[index] = updatedItem

            // Also update in pinnedItems if present
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
                pinnedItems[pinnedIndex] = updatedItem
            }
            if let stackIndex = pasteStack.firstIndex(where: { $0.id == id }) {
                pasteStack[stackIndex] = updatedItem
                savePasteStack()
            }

            saveHistory()
            #if ENABLE_SYNC
                queueItemUpdateForSync(updatedItem)
            #endif
            logger.debug("Updated content for item \(id)")
        }
    }

    /// Update edit-sheet fields in one save so row-owned sheets do not race multiple persistence writes.
    func updateItem(
        id: UUID,
        newContent: String? = nil,
        title: String?,
        tags: [String],
        collection: String,
        note: String?,
        updateMetadata: Bool
    ) {
        if updateMetadata, licenseService?.isPro != true {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.organization, licenseService: ls)
            }
            return
        }

        let normalizedTags = Array(
            Set(
                tags
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        .sorted()
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (trimmedTitle?.isEmpty ?? true) ? nil : trimmedTitle
        let trimmedCollection = collection.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalCollection = trimmedCollection.isEmpty ? "Default" : trimmedCollection
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalNote = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote

        func updatedCopy(from existing: ClipboardItem) -> ClipboardItem? {
            let content: ClipboardContent
            if let newContent {
                guard !newContent.isEmpty else { return nil }
                content = .text(newContent)
            } else {
                content = existing.content
            }

            return ClipboardItem(
                id: existing.id,
                content: content,
                timestamp: existing.timestamp,
                sourceAppBundleID: existing.sourceAppBundleID,
                sourceAppName: existing.sourceAppName,
                pasteCount: existing.pasteCount,
                title: updateMetadata ? finalTitle : existing.title,
                tags: updateMetadata ? normalizedTags : existing.tags,
                collection: updateMetadata ? finalCollection : existing.collection,
                note: updateMetadata ? finalNote : existing.note,
                ocrText: existing.ocrText,
                modificationDate: newContent == nil ? existing.modificationDate : Date()
            )
        }

        guard let index = history.firstIndex(where: { $0.id == id }),
              let updatedItem = updatedCopy(from: history[index])
        else { return }

        history[index] = updatedItem
        if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
            pinnedItems[pinnedIndex] = updatedItem
        }
        if let stackIndex = pasteStack.firstIndex(where: { $0.id == id }) {
            pasteStack[stackIndex] = updatedItem
            savePasteStack()
        }

        saveHistory()
        #if ENABLE_SYNC
            queueItemUpdateForSync(updatedItem)
        #endif
        logger.debug("Updated edit-sheet fields for item \(id)")
    }

    /// Update an item's note
    func updateItemNote(id: UUID, note: String?) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.itemNotes, licenseService: ls)
            }
            return
        }
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalNote = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote

        if let index = history.firstIndex(where: { $0.id == id }) {
            history[index].note = finalNote

            // Also update in pinnedItems if present
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
                pinnedItems[pinnedIndex].note = finalNote
            }
            if let stackIndex = pasteStack.firstIndex(where: { $0.id == id }) {
                pasteStack[stackIndex].note = finalNote
                savePasteStack()
            }

            saveHistory()
            #if ENABLE_SYNC
                queueItemUpdateForSync(history[index])
            #endif
            logger.debug("Updated note for item \(id)")
        }
    }

    func updateItemTitle(id: UUID, title: String?) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.organization, licenseService: ls)
            }
            return
        }
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (trimmedTitle?.isEmpty ?? true) ? nil : trimmedTitle

        if let index = history.firstIndex(where: { $0.id == id }) {
            history[index].title = finalTitle
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
                pinnedItems[pinnedIndex].title = finalTitle
            }
            if let stackIndex = pasteStack.firstIndex(where: { $0.id == id }) {
                pasteStack[stackIndex].title = finalTitle
                savePasteStack()
            }
            saveHistory()
            #if ENABLE_SYNC
                queueItemUpdateForSync(history[index])
            #endif
            logger.debug("Updated title for item \(id)")
        }
    }

    private func resolvedPasteModeForForegroundApp() -> PasteMode {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return SettingsModel.shared.pasteMode(for: bundleID) ?? SettingsModel.shared.defaultPasteMode
    }

    private func savePasteStack() {
        guard persistenceEnabled, !usesIsolatedStorage, !isIsolatedAIQAMode, unreadableHistory == nil else { return }
        let ids = pasteStack.map(\.id.uuidString)
        UserDefaults.standard.set(ids, forKey: "pasteStackIDs")
    }

    private func loadPasteStack() {
        guard !usesIsolatedStorage, !isIsolatedAIQAMode, let ids = UserDefaults.standard.array(forKey: "pasteStackIDs") as? [String] else {
            pasteStack = []
            return
        }
        pasteStack = Self.items(withSavedIDs: ids, in: history)
    }

    /// The clips with these IDs, in the saved order. A repeated ID in an imported file must not crash.
    nonisolated static func items(withSavedIDs ids: [String], in history: [ClipboardItem]) -> [ClipboardItem] {
        let map = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids
            .compactMap(UUID.init(uuidString:))
            .compactMap { map[$0] }
    }

    /// The first clip for each ID.
    nonisolated static func uniqued(_ items: [ClipboardItem]) -> [ClipboardItem] {
        var seen: Set<UUID> = []
        return items.filter { seen.insert($0.id).inserted }
    }

    func updateItemTags(id: UUID, tags: [String]) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.organization, licenseService: ls)
            }
            return
        }
        let normalized = Array(
            Set(
                tags
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        )
        .sorted()

        if let index = history.firstIndex(where: { $0.id == id }) {
            history[index].tags = normalized
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
                pinnedItems[pinnedIndex].tags = normalized
            }
            saveHistory()
            #if ENABLE_SYNC
                queueItemUpdateForSync(history[index])
            #endif
            logger.debug("Updated tags for item \(id)")
        }
    }

    func updateItemCollection(id: UUID, collection: String) {
        guard licenseService?.isPro == true else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.organization, licenseService: ls)
            }
            return
        }
        let trimmed = collection.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalCollection = trimmed.isEmpty ? "Default" : trimmed

        if let index = history.firstIndex(where: { $0.id == id }) {
            history[index].collection = finalCollection
            if let pinnedIndex = pinnedItems.firstIndex(where: { $0.id == id }) {
                pinnedItems[pinnedIndex].collection = finalCollection
            }
            saveHistory()
            #if ENABLE_SYNC
                queueItemUpdateForSync(history[index])
            #endif
            logger.debug("Updated collection for item \(id)")
        }
    }

    func availableCollections() -> [String] {
        let names = Set(history.map(\.collection).filter { !$0.isEmpty })
        let withDefault = names.union(["Default"])
        return withDefault.sorted()
    }

    @discardableResult
    func mergeItems(withIDs ids: [UUID], separator: String = "\n") -> ClipboardItem? {
        let textItems = ids.compactMap { id in
            history.first(where: { $0.id == id })
        }
        .compactMap { item -> ClipboardItem? in
            if case .text = item.content { return item }
            return nil
        }

        guard textItems.count >= 2 else { return nil }

        let mergedText = textItems.compactMap { item -> String? in
            if case let .text(text) = item.content { return text }
            return nil
        }
        .joined(separator: separator)

        let allTags = Array(Set(textItems.flatMap(\.tags))).sorted()
        let mergedItem = ClipboardItem(
            content: .text(mergedText),
            sourceAppBundleID: "com.saneclip.app",
            sourceAppName: "SaneClip",
            tags: allTags,
            collection: textItems.first?.collection ?? "Default",
            note: "Merged \(textItems.count) clips"
        )
        addItem(mergedItem)
        return mergedItem
    }

    func isPinned(_ item: ClipboardItem) -> Bool {
        pinnedItems.contains { $0.id == item.id }
    }

    /// Reorder pinned items via drag and drop
    func movePinnedItems(from source: IndexSet, to destination: Int) {
        pinnedItems.move(fromOffsets: source, toOffset: destination)
        saveHistory()
    }

    struct HistoryBackupSummary: Equatable {
        var clips = 0
        var pictures = 0
        var pins = 0
        /// Pictures whose full-size file could not be read, or that an older backup left out.
        var picturesWithoutFile = 0
    }

    /// Export history to JSON data
    func exportHistory() -> Data? {
        try? JSONEncoder().encode(history.map { backupItem(for: $0).item })
    }

    /// Writes a history backup with every picture in it. One clip is held in memory at a time.
    @discardableResult
    func writeHistoryBackup(to url: URL) throws -> HistoryBackupSummary {
        guard unreadableHistory == nil else { throw ImportError.savedHistoryUnreadable }
        let draft = FileManager.default.temporaryDirectory.appendingPathComponent("saneclip-backup-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: draft) }
        try Data().write(to: draft, options: .completeFileProtection)
        let handle = try FileHandle(forWritingTo: draft)
        defer { try? handle.close() }

        var summary = HistoryBackupSummary()
        let encoder = JSONEncoder()
        try handle.write(contentsOf: Data("[".utf8))
        for item in history {
            try autoreleasepool {
                let (saved, hasFullPicture) = backupItem(for: item)
                if summary.clips > 0 { try handle.write(contentsOf: Data(",".utf8)) }
                try handle.write(contentsOf: encoder.encode(saved))
                summary.clips += 1
                if saved.pinOrder != nil { summary.pins += 1 }
                if case .image = item.content {
                    summary.pictures += 1
                    if !hasFullPicture { summary.picturesWithoutFile += 1 }
                }
            }
        }
        try handle.write(contentsOf: Data("]".utf8))
        try handle.synchronize()
        try Data(contentsOf: draft, options: .mappedIfSafe).write(to: url, options: .atomic)
        return summary
    }

    private func backupItem(for item: ClipboardItem) -> (item: SavedClipboardItem, hasFullPicture: Bool) {
        var text = "[Image]"
        var imageData: Data?
        var hasFullPicture = true
        switch item.content {
        case let .text(string):
            text = string
        case let .image(image):
            imageData = originalImageData(for: item.id)
            if imageData == nil {
                // Before the first save the picture in memory is still the original.
                hasFullPicture = !originalImageExists(for: item.id) && !thumbnailExists(for: item.id)
                imageData = image === Self.unopenedPicture ? nil : pngData(for: image)
            }
        }
        return (
            SavedClipboardItem(
                id: item.id,
                text: text,
                timestamp: item.timestamp,
                sourceAppBundleID: item.sourceAppBundleID,
                sourceAppName: item.sourceAppName,
                pasteCount: item.pasteCount,
                title: item.title,
                tags: item.tags,
                collection: item.collection,
                note: item.note,
                ocrText: item.ocrText,
                imageData: imageData,
                pinOrder: pinnedItems.firstIndex { $0.id == item.id },
                modificationDate: item.modificationDate
            ),
            hasFullPicture
        )
    }

    // MARK: - Persistence

    private var appStorageDirectory: URL {
        if let storageDirectoryOverride {
            try? FileManager.default.createDirectory(at: storageDirectoryOverride, withIntermediateDirectories: true)
            return storageDirectoryOverride
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appFolder = appSupport.appendingPathComponent("SaneClip", isDirectory: true)
        try? FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
        return appFolder
    }

    private var historyFileURL: URL {
        appStorageDirectory.appendingPathComponent("history.json")
    }

    private var thumbnailsDirectory: URL {
        let dir = appStorageDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var imageDataDirectory: URL {
        let dir = appStorageDirectory.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func pngData(for image: NSImage) -> Data? {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData)
        else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// Stands in for a picture file that is on disk but cannot be opened now.
    private static let unopenedPicture = NSImage(systemSymbolName: "photo", accessibilityDescription: nil) ?? NSImage()

    private static let encryptedAssetPrefix = Data("SANECLIP-ENC1\n".utf8)

    private func assetDataForWriting(_ data: Data) throws -> Data {
        guard SettingsModel.shared.encryptHistory else { return data }
        return try Self.encryptedAssetPrefix + HistoryEncryption.encrypt(data)
    }

    private func assetDataForReading(_ data: Data) throws -> Data {
        guard data.starts(with: Self.encryptedAssetPrefix) else { return data }
        return try HistoryEncryption.decrypt(Data(data.dropFirst(Self.encryptedAssetPrefix.count)))
    }

    func storedPictureFiles() -> [URL] {
        guard !isIsolatedAIQAMode else { return [] }
        return [imageDataDirectory, thumbnailsDirectory]
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { ["png", "jpg"].contains($0.pathExtension.lowercased()) }
    }

    /// Encrypts one picture file that is still plain. False when it should be encrypted and is not.
    func encryptStoredPicture(at file: URL) -> Bool {
        guard SettingsModel.shared.encryptHistory else { return true }
        do {
            let head = try FileHandle(forReadingFrom: file)
            defer { try? head.close() }
            guard try head.read(upToCount: Self.encryptedAssetPrefix.count) != Self.encryptedAssetPrefix else { return true }
            try assetDataForWriting(Data(contentsOf: file)).write(to: file, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            logger.error("Could not encrypt a saved picture: \(error.localizedDescription)")
            // A clip deleted meanwhile is not a failure.
            return !FileManager.default.fileExists(atPath: file.path)
        }
    }

    func encryptStoredPicturesInBackground() {
        guard persistenceEnabled, !isIsolatedAIQAMode else { return }
        Task { @MainActor in
            var failures = 0
            for file in storedPictureFiles() {
                if !encryptStoredPicture(at: file) { failures += 1 }
                // Keeps the app responsive with a large history.
                await Task.yield()
            }
            guard failures > 0 else { return }
            NotificationCenter.default.post(name: .storedPicturesNotEncrypted, object: failures)
        }
    }

    private func saveOriginalImageData(image: NSImage, id: UUID) -> String? {
        guard !isIsolatedAIQAMode else { return nil }
        guard let pngData = pngData(for: image) else {
            logger.warning("Failed to create PNG data for item \(id)")
            return nil
        }

        let filename = "\(id.uuidString).png"
        let fileURL = imageDataDirectory.appendingPathComponent(filename)
        do {
            let data = try assetDataForWriting(pngData)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            return filename
        } catch {
            logger.warning("Failed to write image data: \(error.localizedDescription)")
            return nil
        }
    }

    /// Save a downsized thumbnail for an image item, returns the filename
    private func saveThumbnail(image: NSImage, id: UUID) -> String? {
        do {
            return try writeThumbnail(image: image, id: id, exclusive: false)
        } catch {
            logger.warning("Failed to write thumbnail")
            return nil
        }
    }

    private func writeThumbnail(image: NSImage, id: UUID, exclusive: Bool) throws -> String? {
        guard !isIsolatedAIQAMode else { return nil }
        let maxDimension: CGFloat = 200
        let size = image.size

        // Calculate downsized dimensions preserving aspect ratio
        let scale: CGFloat = if size.width > maxDimension || size.height > maxDimension {
            min(maxDimension / size.width, maxDimension / size.height)
        } else {
            1.0
        }
        let newSize = NSSize(width: size.width * scale, height: size.height * scale)

        // Draw downsized image
        let resized = NSImage(size: newSize)
        resized.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: newSize),
                   from: NSRect(origin: .zero, size: size),
                   operation: .copy,
                   fraction: 1.0)
        resized.unlockFocus()

        // Save as JPEG
        guard let tiffData = resized.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        else {
            logger.warning("Failed to create thumbnail JPEG for item \(id)")
            return nil
        }

        let filename = "\(id.uuidString).jpg"
        let fileURL = thumbnailsDirectory.appendingPathComponent(filename)
        let data = try assetDataForWriting(jpegData)
        try data.write(to: fileURL, options: [exclusive ? .withoutOverwriting : .atomic, .completeFileProtection])
        return filename
    }

    /// Delete the thumbnail file for a given item ID
    private func deleteThumbnail(id: UUID) {
        guard !isIsolatedAIQAMode else { return }
        let fileURL = thumbnailsDirectory.appendingPathComponent("\(id.uuidString).jpg")
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func deleteOriginalImageData(id: UUID) {
        guard !isIsolatedAIQAMode else { return }
        let fileURL = imageDataDirectory.appendingPathComponent("\(id.uuidString).png")
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func deleteImageAssets(id: UUID) {
        guard !isIsolatedAIQAMode else { return }
        deleteThumbnail(id: id)
        deleteOriginalImageData(id: id)
    }

    /// Load a thumbnail image from disk
    private func loadThumbnail(filename: String) -> NSImage? {
        guard !isIsolatedAIQAMode else { return nil }
        let fileURL = thumbnailsDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? assetDataForReading(data)
        else {
            return nil
        }
        return NSImage(data: decoded)
    }

    private func loadOriginalImageData(filename: String) -> NSImage? {
        guard !isIsolatedAIQAMode else { return nil }
        let fileURL = imageDataDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? assetDataForReading(data)
        else {
            return nil
        }
        return NSImage(data: decoded)
    }

    private func originalImageData(for id: UUID) -> Data? {
        guard !isIsolatedAIQAMode,
              let data = try? Data(contentsOf: imageDataDirectory.appendingPathComponent(originalImageFilename(for: id)))
        else { return nil }
        return try? assetDataForReading(data)
    }

    /// Puts a picture from a backup on disk and returns the small copy history keeps in memory.
    private func storeBackupPicture(_ data: Data, image: NSImage, id: UUID, created: inout [URL]) throws -> NSImage {
        guard persistenceEnabled else { throw ImportError.saveFailed }
        let original = imageDataDirectory.appendingPathComponent(originalImageFilename(for: id))
        do {
            try assetDataForWriting(data).write(to: original, options: [.withoutOverwriting, .completeFileProtection])
        } catch {
            throw ImportError.saveFailed
        }
        created.append(original)
        do {
            guard let name = try writeThumbnail(image: image, id: id, exclusive: true) else { return image }
            created.append(thumbnailsDirectory.appendingPathComponent(name))
            return loadThumbnail(filename: name) ?? image
        } catch {
            throw ImportError.saveFailed
        }
    }

    private func originalImageFilename(for id: UUID) -> String {
        "\(id.uuidString).png"
    }

    private func thumbnailFilename(for id: UUID) -> String {
        "\(id.uuidString).jpg"
    }

    private func originalImageExists(for id: UUID) -> Bool {
        guard !isIsolatedAIQAMode else { return false }
        return FileManager.default.fileExists(
            atPath: imageDataDirectory.appendingPathComponent(originalImageFilename(for: id)).path
        )
    }

    private func thumbnailExists(for id: UUID) -> Bool {
        guard !isIsolatedAIQAMode else { return false }
        return FileManager.default.fileExists(
            atPath: thumbnailsDirectory.appendingPathComponent(thumbnailFilename(for: id)).path
        )
    }

    /// Prefer on-disk original PNG so paste/export/sync stay full-res while history keeps thumbnails in RAM.
    func fullResolutionImage(for item: ClipboardItem) -> NSImage? {
        guard case let .image(fallback) = item.content else { return nil }
        if let original = loadOriginalImageData(filename: originalImageFilename(for: item.id)) {
            return original
        }
        return fallback === Self.unopenedPicture ? nil : fallback
    }

    /// Sync payload uses full-resolution image bytes when available on disk.
    func sharedContent(for item: ClipboardItem) -> SharedClipboardContent? {
        switch item.content {
        case let .text(string):
            return .text(string)
        case let .image(image):
            guard image !== Self.unopenedPicture else { return nil }
            if !isIsolatedAIQAMode {
                let filename = originalImageFilename(for: item.id)
                let fileURL = imageDataDirectory.appendingPathComponent(filename)
                if let data = try? Data(contentsOf: fileURL),
                   let decoded = try? assetDataForReading(data),
                   let image = NSImage(data: decoded) {
                    return .imageData(
                        decoded,
                        width: Int(image.size.width),
                        height: Int(image.size.height)
                    )
                }
            }
            return item.sharedContent
        }
    }

    /// After assets are on disk, keep only ≤200px thumbnails resident in history/pins/stack.
    private func demoteInMemoryImagesToThumbnails() {
        func demoted(_ item: ClipboardItem) -> ClipboardItem {
            guard case .image = item.content,
                  originalImageExists(for: item.id),
                  let thumb = loadThumbnail(filename: thumbnailFilename(for: item.id))
            else {
                return item
            }
            return ClipboardItem(
                id: item.id,
                content: .image(thumb),
                timestamp: item.timestamp,
                sourceAppBundleID: item.sourceAppBundleID,
                sourceAppName: item.sourceAppName,
                pasteCount: item.pasteCount,
                title: item.title,
                tags: item.tags,
                collection: item.collection,
                note: item.note,
                ocrText: item.ocrText,
                modificationDate: item.modificationDate
            )
        }

        history = history.map(demoted)
        pinnedItems = pinnedItems.map(demoted)
        pasteStack = pasteStack.map(demoted)
    }

    @discardableResult
    func saveHistory(encrypt: (Data) throws -> Data = HistoryEncryption.encrypt) -> Bool {
        guard persistenceEnabled, !isIsolatedAIQAMode else { return false }
        // The file on disk still holds clips this session could not read. Never write over it.
        guard unreadableHistory == nil else { return false }
        ensurePinnedItemsPersistedInHistory()

        // Save text items directly. For images: reuse on-disk originals/thumbnails when present
        // so thumbnail-only in-memory items never overwrite full-resolution PNGs.
        let savedItems = history.compactMap { item -> SavedClipboardItem? in
            switch item.content {
            case let .text(string):
                return SavedClipboardItem(
                    id: item.id,
                    text: string,
                    timestamp: item.timestamp,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    pasteCount: item.pasteCount,
                    title: item.title,
                    tags: item.tags,
                    collection: item.collection,
                    note: item.note,
                    ocrText: item.ocrText,
                    modificationDate: item.modificationDate
                )
            case let .image(image):
                let thumbnailFilename: String? = if thumbnailExists(for: item.id) {
                    self.thumbnailFilename(for: item.id)
                } else {
                    image === Self.unopenedPicture ? nil : saveThumbnail(image: image, id: item.id)
                }
                let originalFilename: String? = if originalImageExists(for: item.id) {
                    self.originalImageFilename(for: item.id)
                } else {
                    image === Self.unopenedPicture ? nil : saveOriginalImageData(image: image, id: item.id)
                }
                guard thumbnailFilename != nil || originalFilename != nil else { return nil }
                return SavedClipboardItem(
                    id: item.id,
                    text: "[Image]",
                    timestamp: item.timestamp,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    pasteCount: item.pasteCount,
                    title: item.title,
                    tags: item.tags,
                    collection: item.collection,
                    note: item.note,
                    imageThumbnailFilename: thumbnailFilename,
                    imageDataFilename: originalFilename,
                    ocrText: item.ocrText,
                    modificationDate: item.modificationDate
                )
            }
        }

        // A missing picture must not prevent this or any later text clip from reaching disk.
        if savedItems.count < history.count {
            logger.warning("Skipped unavailable pictures while saving clipboard history")
        }
        do {
            var data = try JSONEncoder().encode(savedItems)

            // Encrypt local clipboard history whenever the user has encryption enabled.
            if SettingsModel.shared.encryptHistory {
                data = try encrypt(data)
            }

            try data.write(to: historyFileURL, options: [.atomic, .completeFileProtection])
            historySaveCount += 1

            // Isolated test storage must not rewrite the customer's pin list.
            if let pinDefaults {
                let pinnedIDs = pinnedItems.map(\.id.uuidString)
                pinDefaults.set(pinnedIDs, forKey: "pinnedItemIDs")
            }

            // Drop full-res bitmaps from RAM now that disk assets are durable.
            demoteInMemoryImagesToThumbnails()

            if !usesIsolatedStorage {
                updateWidgetData()
            }
            return true
        } catch {
            logger.error("Failed to save history: \(error.localizedDescription)")
            return false
        }
    }

    private func ensurePinnedItemsPersistedInHistory() {
        guard !pinnedItems.isEmpty else { return }
        let existingIDs = Set(history.map(\.id))
        let missingPinnedItems = pinnedItems.filter { !existingIDs.contains($0.id) }
        guard !missingPinnedItems.isEmpty else { return }
        history = missingPinnedItems + history
    }

    // MARK: - Widget Support

    func clearWidgetPreviews() {
        guard persistenceEnabled, !usesIsolatedStorage, !isIsolatedAIQAMode, !ClipPreferences.isTestHost else { return }
        clearWidgetPreviews(clear: { try SharedClipboardCachePrivacy.clearPlaintextCaches() },
                                 reload: { WidgetCenter.shared.reloadAllTimelines() })
    }

    func clearWidgetPreviews(clear: () throws -> Void, reload: () -> Void) {
        defer { reload() }
        do {
            try clear()
        } catch {
            logger.warning("Failed to clear private shared clipboard caches")
        }
    }

    /// Updates widget data in the shared App Group container
    private func updateWidgetData() {
        guard persistenceEnabled, !usesIsolatedStorage, !isIsolatedAIQAMode else { return }
        if SettingsModel.shared.requireTouchID || SharedClipboardCachePrivacy.shouldWithholdPlaintextCaches() {
            clearWidgetPreviews()
            return
        }

        // Convert history items to widget format
        let recentWidgetItems = history.prefix(10).map { item in
            WidgetClipboardItem(
                id: item.id,
                preview: item.preview,
                timestamp: item.timestamp,
                isPinned: isPinned(item),
                sourceAppName: item.sourceAppName,
                contentType: widgetContentType(for: item)
            )
        }

        // Convert pinned items to widget format
        let pinnedWidgetItems = pinnedItems.map { item in
            WidgetClipboardItem(
                id: item.id,
                preview: item.preview,
                timestamp: item.timestamp,
                isPinned: true,
                sourceAppName: item.sourceAppName,
                contentType: widgetContentType(for: item)
            )
        }

        let container = WidgetDataContainer(
            recentItems: Array(recentWidgetItems),
            pinnedItems: pinnedWidgetItems,
            lastUpdated: Date()
        )

        do {
            try container.save()
            // Tell WidgetKit to reload
            WidgetCenter.shared.reloadAllTimelines()
            logger.debug("Updated widget data with \(recentWidgetItems.count) recent, \(pinnedWidgetItems.count) pinned items")
        } catch {
            logger.warning("Failed to update widget data: \(error.localizedDescription)")
        }
    }

    private func widgetContentType(for item: ClipboardItem) -> WidgetClipboardItem.ContentType {
        switch item.content {
        case .text:
            if item.isURL { return .url }
            if item.isCode { return .code }
            return .text
        case .image:
            return .image
        }
    }

    private func loadHistory() {
        guard !isIsolatedAIQAMode else { return }
        guard FileManager.default.fileExists(atPath: historyFileURL.path) else { return }

        // Clips copied, and pins made, while the file could not be read.
        let newClips = history
        let newPins = pinnedItems
        do {
            var data = try Data(contentsOf: historyFileURL)

            // Auto-detect encrypted vs plaintext for seamless migration
            if HistoryEncryption.isEncrypted(data) {
                data = try HistoryEncryption.decrypt(data)
            }

            let items = try JSONDecoder().decode([SavedClipboardItem].self, from: data)
            var repairedMissingThumbnail = false
            let loaded = items.compactMap { saved -> ClipboardItem? in
                let note = saved.note?.isEmpty == true ? nil : saved.note

                // Prefer thumbnails in RAM; load full originals only on paste/export/sync.
                if let thumbnailFilename = saved.imageThumbnailFilename,
                   let image = loadThumbnail(filename: thumbnailFilename) {
                    return ClipboardItem(
                        id: saved.id,
                        content: .image(image),
                        timestamp: saved.timestamp,
                        sourceAppBundleID: saved.sourceAppBundleID,
                        sourceAppName: saved.sourceAppName,
                        pasteCount: saved.pasteCount,
                        title: saved.title,
                        tags: saved.tags,
                        collection: saved.collection,
                        note: note,
                        ocrText: saved.ocrText,
                        modificationDate: saved.modificationDate
                    )
                }

                if let originalFilename = saved.imageDataFilename,
                   let image = loadOriginalImageData(filename: originalFilename) {
                    let resident = residentThumbnail(from: image, id: saved.id)
                    if resident !== image {
                        repairedMissingThumbnail = true
                    }
                    return ClipboardItem(
                        id: saved.id,
                        content: .image(resident),
                        timestamp: saved.timestamp,
                        sourceAppBundleID: saved.sourceAppBundleID,
                        sourceAppName: saved.sourceAppName,
                        pasteCount: saved.pasteCount,
                        title: saved.title,
                        tags: saved.tags,
                        collection: saved.collection,
                        note: note,
                        ocrText: saved.ocrText,
                        modificationDate: saved.modificationDate
                    )
                }

                // The picture is there but cannot be opened now, for example while the
                // Keychain is locked. Keep its place so the next save does not drop it.
                if thumbnailExists(for: saved.id) || originalImageExists(for: saved.id),
                   saved.imageThumbnailFilename != nil || saved.imageDataFilename != nil,
                   Self.unopenedPicture.isValid {
                    logger.warning("Picture for item \(saved.id) could not be opened")
                    return ClipboardItem(
                        id: saved.id,
                        content: .image(Self.unopenedPicture),
                        timestamp: saved.timestamp,
                        sourceAppBundleID: saved.sourceAppBundleID,
                        sourceAppName: saved.sourceAppName,
                        pasteCount: saved.pasteCount,
                        title: saved.title,
                        tags: saved.tags,
                        collection: saved.collection,
                        note: note,
                        ocrText: saved.ocrText,
                        modificationDate: saved.modificationDate
                    )
                }

                // Skip image items whose thumbnail is missing (file deleted externally)
                if saved.imageThumbnailFilename != nil || saved.imageDataFilename != nil {
                    logger.warning("Image assets missing for item \(saved.id), skipping")
                    return nil
                }

                // Text item
                return ClipboardItem(
                    id: saved.id,
                    content: .text(saved.text),
                    timestamp: saved.timestamp,
                    sourceAppBundleID: saved.sourceAppBundleID,
                    sourceAppName: saved.sourceAppName,
                    pasteCount: saved.pasteCount,
                    title: saved.title,
                    tags: saved.tags,
                    collection: saved.collection,
                    note: note,
                    ocrText: saved.ocrText,
                    modificationDate: saved.modificationDate
                )
            }

            history = Self.uniqued(newClips + loaded)

            // Restore pinned items from saved IDs, in the customer's order. Isolated tests keep their own pins.
            if let pinnedIDs = pinDefaults?.stringArray(forKey: "pinnedItemIDs") {
                pinnedItems = Self.uniqued(newPins + Self.items(withSavedIDs: pinnedIDs, in: history))
            }

            let wasUnreadable = unreadableHistory != nil
            unreadableHistory = nil
            if wasUnreadable {
                let newStack = pasteStack
                loadPasteStack()
                pasteStack += newStack
                savePasteStack()
                saveHistory()
                resumeSyncAfterHistoryRecovery()
                logger.info("Saved history opened again")
            }

            // A missing thumbnail used to leave the full PNG in history until some
            // later save. Write the thumbnail now and keep only that image resident.
            if repairedMissingThumbnail {
                saveHistory()
            }

            // Pictures saved before encryption was turned on, or before this version.
            if SettingsModel.shared.encryptHistory {
                encryptStoredPicturesInBackground()
            }
        } catch {
            logger.error("Failed to load history: \(error.localizedDescription)")
            if unreadableHistory == nil {
                unreadableHistory = UnreadableFile.setAside(historyFileURL)
            }
            nextHistoryLoadRetry = Date().addingTimeInterval(10)
        }
    }

    /// A locked Keychain usually opens a moment later, so keep trying while the app runs.
    private func retryHistoryLoadIfDue() {
        guard unreadableHistory != nil, Date() >= nextHistoryLoadRetry else { return }
        loadHistory()
    }

    /// Tries the saved history again now. True when it opened.
    @discardableResult
    func retryLoadingHistory() -> Bool {
        guard unreadableHistory != nil else { return true }
        loadHistory()
        return unreadableHistory == nil
    }

    /// The customer gave up on the old file. Allowed only when a copy of it was kept.
    @discardableResult
    func startNewHistory() -> Bool {
        guard let unreadableHistory, unreadableHistory.copy != nil else { return false }
        self.unreadableHistory = nil
        saveHistory()
        savePasteStack()
        resumeSyncAfterHistoryRecovery()
        return true
    }

    private func resumeSyncAfterHistoryRecovery() {
        #if ENABLE_SYNC
            guard !usesIsolatedStorage, Self.shared === self else { return }
            SyncCoordinator.shared.historyBecameReadable()
        #endif
    }

    /// Thumbnail for RAM when the JPEG is missing. Returns the original image
    /// only when the thumbnail cannot be written.
    private func residentThumbnail(from image: NSImage, id: UUID) -> NSImage {
        if let existing = loadThumbnail(filename: thumbnailFilename(for: id)) {
            return existing
        }
        guard let filename = saveThumbnail(image: image, id: id),
              let thumb = loadThumbnail(filename: filename)
        else {
            return image
        }
        return thumb
    }

    /// The limit to apply when a clip is added, or nil to keep everything.
    private func effectiveHistoryLimit(countBefore: Int) -> (limit: Int, isBasic: Bool)? {
        // An unresolved App Store entitlement is not a downgrade.
        guard let licenseService else { return nil }
        if licenseService.usesAppStorePurchase, !licenseService.hasCompletedPurchaseStateRefresh { return nil }
        #if SETAPP
            let hasBasicTier = false
        #else
            let hasBasicTier = licenseService.usesAppStorePurchase || licenseService.hasExpiredProTrial
        #endif
        let isPro = licenseService.isPro
        guard let limit = Self.limitForNewClip(
            chosen: maxHistorySize,
            isPro: isPro,
            hasBasicTier: hasBasicTier,
            isFirstUploadPending: isFirstSyncUploadPending(),
            countBefore: countBefore
        ) else { return nil }
        return (limit, hasBasicTier && !isPro)
    }

    /// An expired direct trial follows App Store Basic. Setapp keeps the chosen limit.
    /// After a licence change, or while the first iCloud upload runs, history may be
    /// longer than the limit. Then one clip in pushes at most one clip out.
    nonisolated static func limitForNewClip(
        chosen: Int, isPro: Bool, hasBasicTier: Bool, isFirstUploadPending: Bool, countBefore: Int
    ) -> Int? {
        let limit = historyLimit(maxHistorySize: chosen, isPro: isPro || !hasBasicTier)
        guard limit != .max else { return nil }
        return isPro && !isFirstUploadPending ? limit : max(limit, countBefore)
    }

    /// Internal (not private) so the paste-stack trim-protection can be tested.
    /// Runs when a clip is added, never on a timer and never on a licence change.
    func enforceHistoryLimitIfNeeded(saveAfterTrim: Bool = true, countBefore: Int) {
        guard !isIsolatedAIQAMode else { return }
        guard let effectiveMax = effectiveHistoryLimit(countBefore: countBefore) else { return }
        trimHistory(to: effectiveMax.limit, saveAfterTrim: saveAfterTrim, replaceOldest: effectiveMax.isBasic)
    }

    /// The customer picked a smaller limit in Settings.
    func customerLoweredHistoryLimit(to limit: Int) {
        guard !isIsolatedAIQAMode else { return }
        trimHistory(to: max(limit, 1), saveAfterTrim: true)
    }

    private func trimHistory(to limit: Int, saveAfterTrim: Bool, replaceOldest: Bool = false) {
        guard history.count > limit else { return }

        // Paste-stack items AND pinned items must survive the trim: the stack is
        // persisted by id, and a pin is an explicit "keep this". Evicting either
        // (and deleting image assets) empties the stack or drops the pin on next
        // launch. The pinnedItems filter below assumed a guard the trim omitted.
        let protectedIDs = Set(pasteStack.map(\.id))
            .union(pinnedItems.map(\.id))
            .union(pendingSyncUploadIDs())

        // Keep the new copy even if every older clip is protected.
        // Explicit limit changes and Pro still rescue protected items outside the prefix.
        let candidates = replaceOldest ? history.dropFirst() : history.suffix(from: limit)
        let removedIDs = Set(candidates.reversed().lazy
            .filter { item in
                // The original may be recoverable when the Keychain is available again.
                if case let .image(image) = item.content, image === Self.unopenedPicture { return false }
                return !protectedIDs.contains(item.id)
            }
            .prefix(history.count - limit)
            .map(\.id))
        guard !removedIDs.isEmpty else { return }

        for item in history where removedIDs.contains(item.id) {
            if case .image = item.content {
                deleteImageAssets(id: item.id)
            }
        }
        history.removeAll { removedIDs.contains($0.id) }
        pinnedItems = pinnedItems.filter { pinned in
            history.contains { $0.id == pinned.id }
        }
        mergeQueueIDs.subtract(removedIDs)

        if saveAfterTrim {
            saveHistory()
        }
    }

    // MARK: - Import History

    enum ImportError: Error, LocalizedError {
        case invalidFormat
        case readFailed
        case decodeFailed
        case savedHistoryUnreadable
        case saveFailed

        var errorDescription: String? {
            switch self {
            case .invalidFormat: "Invalid file format"
            case .readFailed: "Could not read file"
            case .decodeFailed: "Could not decode history data"
            case .saveFailed: "Could not save the imported clips. Your previous history is unchanged. Check free space and Keychain access, then try again."
            case .savedHistoryUnreadable: "Your saved clip history cannot be opened right now. Unlock your Keychain and try again."
            }
        }
    }

    private struct LegacyExportedClipboardItem: Decodable {
        let id: String
        let timestamp: String
        let text: String
        let sourceAppBundleID: String?
        let sourceAppName: String?
        let pasteCount: Int?
        let title: String?
        let tags: [String]?
        let collection: String?
        let note: String?

        func savedItem() -> SavedClipboardItem? {
            guard let uuid = UUID(uuidString: id),
                  let date = ISO8601DateFormatter().date(from: timestamp)
            else {
                return nil
            }

            return SavedClipboardItem(
                id: uuid,
                text: text,
                timestamp: date,
                sourceAppBundleID: sourceAppBundleID,
                sourceAppName: sourceAppName,
                pasteCount: pasteCount ?? 0,
                title: title,
                tags: tags ?? [],
                collection: collection ?? "Default",
                note: note
            )
        }
    }

    private nonisolated static func decodeImportedHistoryItems(from data: Data) -> [SavedClipboardItem]? {
        let decoder = JSONDecoder()
        if let items = try? decoder.decode([SavedClipboardItem].self, from: data) {
            return items
        }

        guard let legacyItems = try? decoder.decode([LegacyExportedClipboardItem].self, from: data) else {
            return nil
        }

        let converted = legacyItems.compactMap { $0.savedItem() }
        return converted.count == legacyItems.count ? converted : nil
    }

    /// What a backup holds, read before the customer chooses Merge or Replace All.
    nonisolated static func summaryOfBackup(at url: URL) throws -> HistoryBackupSummary {
        let items = try backupItems(at: url)
        let pictures = items.filter { $0.imageData != nil || $0.text == "[Image]" }
        return HistoryBackupSummary(
            clips: items.count,
            pictures: pictures.count,
            pins: items.filter { $0.pinOrder != nil }.count,
            picturesWithoutFile: pictures.filter { $0.imageData == nil }.count
        )
    }

    /// Current backups first, then older public ones. A repeated ID is read once.
    private nonisolated static func backupItems(at url: URL) throws -> [SavedClipboardItem] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw ImportError.readFailed
        }
        guard let items = decodeImportedHistoryItems(from: data) else {
            throw ImportError.decodeFailed
        }
        var seen: Set<UUID> = []
        return items.filter { seen.insert($0.id).inserted }
    }

    /// Import history from a JSON file
    /// - Parameters:
    ///   - url: URL to the JSON file
    ///   - merge: If true, merge with existing history; if false, replace entirely
    ///   - keepPins: With replace, keep the clips pinned now. The caller asks before passing false.
    ///   - onDamagedPictures: Reports how many pictures fell back to their labels after a successful save.
    /// - Returns: Number of items imported
    @discardableResult
    func importHistory(
        from url: URL, merge: Bool, keepPins: Bool = true, onDamagedPictures: (Int) -> Void = { _ in }
    ) throws -> Int {
        guard !isIsolatedAIQAMode else {
            throw ImportError.readFailed
        }
        let items = try Self.backupItems(at: url)

        let previous = (history, pinnedItems, unreadableHistory)
        var created: [URL] = []
        var committed = false
        defer {
            if !committed {
                (history, pinnedItems, unreadableHistory) = previous
                // Only files this import created with exclusive writes belong to us.
                for url in created { try? FileManager.default.removeItem(at: url) }
            }
        }
        if unreadableHistory != nil {
            // Replace All is a way out when a copy of the old file was kept. Merge is not.
            guard !merge, unreadableHistory?.copy != nil else { throw ImportError.savedHistoryUnreadable }
            unreadableHistory = nil
        }

        let current = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var damagedPictures = 0
        func clip(from saved: SavedClipboardItem) throws -> ClipboardItem {
            var id = saved.id
            var content = ClipboardContent.text(saved.text)
            if saved.text == "[Image]", case let .image(picture)? = current[saved.id]?.content {
                // This Mac still has the picture. Older backups left it out.
                content = .image(picture)
            } else if let data = saved.imageData {
                if let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 {
                    if originalImageExists(for: id) || thumbnailExists(for: id) { id = UUID() }
                    content = try .image(storeBackupPicture(data, image: image, id: id, created: &created))
                } else {
                    damagedPictures += 1
                }
            }
            return ClipboardItem(
                id: id,
                content: content,
                timestamp: saved.timestamp,
                sourceAppBundleID: saved.sourceAppBundleID,
                sourceAppName: saved.sourceAppName,
                pasteCount: saved.pasteCount,
                title: saved.title,
                tags: saved.tags,
                collection: saved.collection,
                note: saved.note?.isEmpty == true ? nil : saved.note,
                ocrText: saved.ocrText,
                modificationDate: saved.modificationDate
            )
        }

        // Skip items with existing IDs when merging
        let wanted = merge ? items.filter { current[$0.id] == nil } : items
        let imported = try wanted.map { saved in try autoreleasepool { try clip(from: saved) } }
        let importedByID = Dictionary(zip(wanted.map(\.id), imported), uniquingKeysWith: { first, _ in first })
        let importedPins = wanted
            .filter { $0.pinOrder != nil }
            .sorted { ($0.pinOrder ?? 0) < ($1.pinOrder ?? 0) }
            .compactMap { importedByID[$0.id] }

        if merge {
            history.append(contentsOf: imported)
            // Sort by timestamp, newest first
            history.sort { $0.timestamp > $1.timestamp }
            pinnedItems = Self.uniqued(pinnedItems + importedPins)
        } else {
            let keptPins = keepPins ? pinnedItems : []
            history = Self.uniqued(imported + keptPins)
            pinnedItems = Self.uniqued(keptPins.map { importedByID[$0.id] ?? $0 } + importedPins)
        }
        guard saveHistory() else { throw ImportError.saveFailed }
        committed = true
        if previous.2 != nil { resumeSyncAfterHistoryRecovery() }
        // Without this the next copied clip would trim the backup to the old limit.
        let limit = SettingsModel.shared.maxHistorySize
        if !SettingsModel.isUnlimitedHistorySize(limit), history.count > limit {
            SettingsModel.shared.maxHistorySize = SettingsModel.historySizeChoice(holding: history.count)
        }
        if damagedPictures > 0 { onDamagedPictures(damagedPictures) }
        return imported.count
    }

    // MARK: - Services Support

    /// Add an item from macOS Services (public wrapper for private addItem)
    func addItemFromService(_ item: ClipboardItem) {
        guard !isIsolatedAIQAMode else { return }
        addItem(item)
    }

    // MARK: - PDF Export

    func exportItemAsPDF(item: ClipboardItem) {
        guard case let .text(text) = item.content else { return }

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.pdf]
        let firstLine = text.components(separatedBy: .newlines).first ?? "clipboard"
        let cleanName = String(
            firstLine.prefix(50)
                .replacingOccurrences(of: "[^a-zA-Z0-9 _\\-]", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        )
        savePanel.nameFieldStringValue = (cleanName.isEmpty ? "clipboard" : cleanName) + ".pdf"

        guard savePanel.runModal() == .OK, let url = savePanel.url else { return }

        // PDF dimensions: US Letter
        let pageWidth: CGFloat = 612
        let pageHeight: CGFloat = 792
        let margin: CGFloat = 72
        let textRect = CGRect(x: margin, y: margin, width: pageWidth - 2 * margin, height: pageHeight - 2 * margin)

        let font = CTFontCreateWithName("Menlo" as CFString, 11, nil)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 4
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraphStyle
        ]
        let attributedString = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributedString)

        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        guard let dataConsumer = CGDataConsumer(url: url as CFURL),
              let pdfContext = CGContext(consumer: dataConsumer, mediaBox: &mediaBox, nil)
        else {
            logger.error("Failed to create PDF context")
            return
        }

        var currentIndex = 0
        while currentIndex < attributedString.length {
            pdfContext.beginPDFPage(nil)

            let path = CGPath(rect: textRect, transform: nil)
            let frameRange = CFRange(location: currentIndex, length: 0)
            let frame = CTFramesetterCreateFrame(framesetter, frameRange, path, nil)

            CTFrameDraw(frame, pdfContext)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            currentIndex += visibleRange.length

            pdfContext.endPDFPage()

            // Safety: break if no progress
            if visibleRange.length == 0 { break }
        }

        pdfContext.closePDF()
        logger.info("Exported clipboard item as PDF to \(url.path)")
    }
}

// swiftlint:enable file_length
