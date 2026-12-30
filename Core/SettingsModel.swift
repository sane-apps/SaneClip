import Combine
import SaneUI
import SwiftUI

/// Hosted tests and the explicit sample tour never share a preferences
/// domain with a signed installation. An unavailable suite must fail closed.
enum ClipPreferences {
    static let isTestHost = SaneClipAppDelegate.isRunningUnderTestHost()
        || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
        || NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.processName == "xctest"

    static let isIsolated = isTestHost || ClipboardManager.isIsolatedAIQAModeEnabled()

    // UserDefaults is thread-safe. Keep a single immutable suite per process.
    private final class Domain: @unchecked Sendable {
        let name = "com.saneclip.testing." + UUID().uuidString
        let defaults: UserDefaults

        init() {
            guard let defaults = UserDefaults(suiteName: name) else {
                preconditionFailure("Private SaneClip preferences unavailable")
            }
            self.defaults = defaults
        }

        func discard() { defaults.removePersistentDomain(forName: name) }
    }

    private static let domain: Domain? = {
        guard isIsolated else { return nil }
        let domain = Domain()
        atexit { ClipPreferences.domain?.discard() }
        return domain
    }()

    static var current: UserDefaults { domain?.defaults ?? .standard }
}

/// Sound to play when pasting from clipboard history
enum PasteSound: String, CaseIterable {
    case off = "Off"
    case tink = "Tink"
    case pop = "Pop"
    case glass = "Glass"

    /// Play the configured sound (no-op for .off)
    func play() {
        switch self {
        case .off: break
        case .tink: NSSound(named: .init("Tink"))?.play()
        case .pop: NSSound(named: .init("Pop"))?.play()
        case .glass: NSSound(named: .init("Glass"))?.play()
        }
    }
}

/// Default paste mode when pasting from history
enum PasteMode: String, CaseIterable {
    case standard = "Standard"
    case plain = "Plain Text"
    case smart = "Smart"

    var description: String {
        switch self {
        case .standard: "Paste the saved clip"
        case .plain: "Always strip formatting"
        case .smart: "Auto-detect: code→plain, URL→cleaned, else→standard"
        }
    }
}

enum CaptureOCRLanguage: String, CaseIterable {
    case automatic
    case englishUS
    case spanish
    case french
    case german

    var displayName: String {
        switch self {
        case .automatic: "Automatic"
        case .englishUS: "English"
        case .spanish: "Spanish"
        case .french: "French"
        case .german: "German"
        }
    }

    var recognitionLanguageCode: String? {
        switch self {
        case .automatic: nil
        case .englishUS: "en-US"
        case .spanish: "es-ES"
        case .french: "fr-FR"
        case .german: "de-DE"
        }
    }

    static func persistedValue(_ value: String) -> CaptureOCRLanguage? {
        CaptureOCRLanguage(rawValue: value) ?? allCases.first { $0.displayName == value }
    }
}

@MainActor
@Observable
class SettingsModel {
    static let shared = SettingsModel()
    nonisolated static let defaultShowInDock = SaneBackgroundAppDefaults.showDockIcon

    nonisolated static let allowedMaxCaptureTextBytes: Set<Int> = [
        0,
        64 * 1024,
        256 * 1024,
        512 * 1024,
        1024 * 1024
    ]

    nonisolated static let allowedMaxCaptureImageBytes: Set<Int> = [
        0,
        2 * 1024 * 1024,
        5 * 1024 * 1024,
        10 * 1024 * 1024,
        25 * 1024 * 1024
    ]

    nonisolated static let unlimitedHistoryValue = 0
    nonisolated static let proHistorySizeChoices = [
        50,
        100,
        200,
        500,
        1000,
        5000,
        unlimitedHistoryValue
    ]

    nonisolated static func normalizedCaptureTextBytes(_ value: Int) -> Int {
        allowedMaxCaptureTextBytes.contains(value) ? value : 256 * 1024
    }

    nonisolated static func normalizedCaptureImageBytes(_ value: Int) -> Int {
        allowedMaxCaptureImageBytes.contains(value) ? value : 5 * 1024 * 1024
    }

    nonisolated static func normalizedMaxHistorySize(_ value: Int) -> Int {
        value <= unlimitedHistoryValue ? unlimitedHistoryValue : value
    }

    nonisolated static func isUnlimitedHistorySize(_ value: Int) -> Bool {
        normalizedMaxHistorySize(value) == unlimitedHistoryValue
    }

    /// Smallest offered limit that holds `count` clips.
    nonisolated static func historySizeChoice(holding count: Int) -> Int {
        proHistorySizeChoices.first { $0 != unlimitedHistoryValue && $0 >= count } ?? unlimitedHistoryValue
    }

    nonisolated static func historySizeLabel(_ value: Int) -> String {
        let normalized = normalizedMaxHistorySize(value)
        return normalized == unlimitedHistoryValue ? "Unlimited" : "\(normalized)"
    }

    var maxHistorySize: Int {
        didSet {
            let normalized = Self.normalizedMaxHistorySize(maxHistorySize)
            if normalized != maxHistorySize {
                maxHistorySize = normalized
                return
            }
            ClipPreferences.current.set(normalized, forKey: "maxHistorySize")
            // Lowering the limit is the customer's own choice, so it trims now.
            let previous = Self.normalizedMaxHistorySize(oldValue)
            let lowered = normalized != Self.unlimitedHistoryValue &&
                (previous == Self.unlimitedHistoryValue || normalized < previous)
            if lowered {
                ClipboardManager.shared?.customerLoweredHistoryLimit(to: normalized)
            }
        }
    }

    /// When enabled, opening history anchors near current mouse cursor instead of menu bar icon.
    var openHistoryAtCursor: Bool {
        didSet {
            ClipPreferences.current.set(openHistoryAtCursor, forKey: "openHistoryAtCursor")
        }
    }

    /// When enabled, history opens as a resizable, free-floating window (not tethered to the menu bar).
    /// The window remembers its last size and screen position between launches.
    var useFloatingHistoryWindow: Bool {
        didSet {
            ClipPreferences.current.set(useFloatingHistoryWindow, forKey: "useFloatingHistoryWindow")
        }
    }

    var showInDock: Bool {
        didSet {
            if !showInDock, !showMenuBarIcon {
                showMenuBarIcon = true
            }
            ClipPreferences.current.set(showInDock, forKey: "showInDock")
            applyDockVisibility()
        }
    }

    var protectPasswords: Bool {
        didSet {
            ClipPreferences.current.set(protectPasswords, forKey: "protectPasswords")
        }
    }

    @ObservationIgnored var clearWidgetPreviews: () -> Void = { ClipboardManager.shared?.clearWidgetPreviews() }

    var requireTouchID: Bool {
        didSet {
            ClipPreferences.current.set(requireTouchID, forKey: "requireTouchID")
            if requireTouchID, !oldValue { clearWidgetPreviews() }
        }
    }

    var excludedApps: [String] {
        didSet {
            ClipPreferences.current.set(excludedApps, forKey: "excludedApps")
        }
    }

    var pasteSound: PasteSound {
        didSet {
            ClipPreferences.current.set(pasteSound.rawValue, forKey: "pasteSound")
        }
    }

    /// Backward-compatible computed property
    var playSounds: Bool {
        pasteSound != .off
    }

    /// Paste stack order: false = FIFO (oldest first), true = LIFO (newest first)
    var pasteStackReversed: Bool {
        didSet {
            ClipPreferences.current.set(pasteStackReversed, forKey: "pasteStackReversed")
        }
    }

    /// Keep the history panel visible after history or paste-stack pastes.
    var keepPasteStackOpenBetweenPastes: Bool {
        didSet {
            ClipPreferences.current.set(keepPasteStackOpenBetweenPastes, forKey: "keepPasteStackOpenBetweenPastes")
        }
    }

    /// When enabled, close the history panel after the last stack item is consumed.
    var autoClosePasteStackWhenEmpty: Bool {
        didSet {
            ClipPreferences.current.set(autoClosePasteStackWhenEmpty, forKey: "autoClosePasteStackWhenEmpty")
        }
    }

    /// Temporarily disable consuming items from the paste stack.
    var pausePasteStackConsumption: Bool {
        didSet {
            ClipPreferences.current.set(pausePasteStackConsumption, forKey: "pausePasteStackConsumption")
        }
    }

    /// Collapse duplicate entries in the paste stack by content hash.
    var collapseDuplicatePasteStackItems: Bool {
        didSet {
            ClipPreferences.current.set(collapseDuplicatePasteStackItems, forKey: "collapseDuplicatePasteStackItems")
        }
    }

    /// Optional per-app paste mode overrides keyed by source bundle ID.
    var perAppPasteModes: [String: String] {
        didSet {
            ClipPreferences.current.set(perAppPasteModes, forKey: "perAppPasteModes")
        }
    }

    var menuBarIcon: String {
        didSet {
            ClipPreferences.current.set(menuBarIcon, forKey: "menuBarIcon")
            NotificationCenter.default.post(name: .menuBarIconChanged, object: menuBarIcon)
        }
    }

    var showMenuBarIcon: Bool {
        didSet {
            if !showMenuBarIcon, !showInDock {
                showInDock = true
            }
            ClipPreferences.current.set(showMenuBarIcon, forKey: "showMenuBarIcon")
            NotificationCenter.default.post(name: .menuBarVisibilityChanged, object: showMenuBarIcon)
        }
    }

    /// Auto-expire items after this many hours (0 = never expire)
    var autoExpireHours: Int {
        didSet {
            ClipPreferences.current.set(autoExpireHours, forKey: "autoExpireHours")
        }
    }

    /// Encrypt clipboard history at rest using AES-GCM
    var encryptHistory: Bool {
        didSet {
            ClipPreferences.current.set(encryptHistory, forKey: "encryptHistory")
            if encryptHistory, !oldValue { clearWidgetPreviews() }
        }
    }

    func changeHistoryEncryption(_ enabled: Bool, encrypt: (Data) throws -> Data = HistoryEncryption.encrypt) throws {
        let previous = encryptHistory
        guard enabled != previous else { return }
        encryptHistory = enabled
        guard let manager = ClipboardManager.shared, manager.saveHistory(encrypt: encrypt) else {
            encryptHistory = previous
            throw SettingsError.historySaveFailed
        }
        if enabled { manager.encryptStoredPicturesInBackground() }
    }

    /// Default paste mode for history items
    var defaultPasteMode: PasteMode {
        didSet {
            ClipPreferences.current.set(defaultPasteMode.rawValue, forKey: "defaultPasteMode")
        }
    }

    /// Maximum text size to capture from clipboard (bytes, UTF-8). 0 disables limit.
    var maxCaptureTextBytes: Int {
        didSet {
            ClipPreferences.current.set(maxCaptureTextBytes, forKey: "maxCaptureTextBytes")
        }
    }

    /// Maximum image size to capture from clipboard/file (bytes). 0 disables limit.
    var maxCaptureImageBytes: Int {
        didSet {
            ClipPreferences.current.set(maxCaptureImageBytes, forKey: "maxCaptureImageBytes")
        }
    }

    /// Run OCR automatically when a screenshot is captured as an image.
    var autoOCRCapturedScreenshots: Bool {
        didSet {
            ClipPreferences.current.set(autoOCRCapturedScreenshots, forKey: "autoOCRCapturedScreenshots")
        }
    }

    /// Add screenshot files macOS saves. Off until the person turns it on, so an update does not ask for the folder.
    var importMacScreenshots: Bool {
        didSet {
            ClipPreferences.current.set(importMacScreenshots, forKey: "importMacScreenshots")
        }
    }

    /// Screenshots created before this moment stay out of history.
    var importMacScreenshotsEnabledAt: Date? {
        didSet {
            if let importMacScreenshotsEnabledAt {
                ClipPreferences.current.set(importMacScreenshotsEnabledAt.timeIntervalSince1970, forKey: "importMacScreenshotsEnabledAt")
            } else {
                ClipPreferences.current.removeObject(forKey: "importMacScreenshotsEnabledAt")
            }
        }
    }

    /// Preferred OCR language for capture workflows.
    var captureOCRLanguage: CaptureOCRLanguage {
        didSet {
            ClipPreferences.current.set(captureOCRLanguage.rawValue, forKey: "captureOCRLanguage")
        }
    }

    func isAppExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedApps.contains(bundleID)
    }

    func addExcludedApp(_ bundleID: String) {
        if !excludedApps.contains(bundleID) {
            excludedApps.append(bundleID)
        }
    }

    func removeExcludedApp(_ bundleID: String) {
        excludedApps.removeAll { $0 == bundleID }
    }

    init() {
        maxHistorySize = Self.normalizedMaxHistorySize(
            ClipPreferences.current.object(forKey: "maxHistorySize") as? Int ?? 50
        )
        openHistoryAtCursor = ClipPreferences.current.object(forKey: "openHistoryAtCursor") as? Bool ?? false
        useFloatingHistoryWindow = ClipPreferences.current.object(forKey: "useFloatingHistoryWindow") as? Bool ?? false
        showInDock = ClipPreferences.current.object(forKey: "showInDock") as? Bool ?? Self.defaultShowInDock
        protectPasswords = ClipPreferences.current.object(forKey: "protectPasswords") as? Bool ?? true
        requireTouchID = ClipPreferences.current.object(forKey: "requireTouchID") as? Bool ?? false
        excludedApps = ClipPreferences.current.object(forKey: "excludedApps") as? [String] ?? []
        // Migrate from old playSounds bool → new pasteSound enum
        if let raw = ClipPreferences.current.string(forKey: "pasteSound"),
           let sound = PasteSound(rawValue: raw) {
            pasteSound = sound
        } else if let oldBool = ClipPreferences.current.object(forKey: "playSounds") as? Bool {
            pasteSound = oldBool ? .pop : .off
        } else {
            pasteSound = .off
        }
        menuBarIcon = ClipPreferences.current.object(forKey: "menuBarIcon") as? String ?? "list.clipboard.fill"
        showMenuBarIcon = ClipPreferences.current.object(forKey: "showMenuBarIcon") as? Bool ?? true
        autoExpireHours = ClipPreferences.current.object(forKey: "autoExpireHours") as? Int ?? 0
        // Basic default must be non-contradictory with Pro gating.
        encryptHistory = ClipPreferences.current.object(forKey: "encryptHistory") as? Bool ?? false
        pasteStackReversed = ClipPreferences.current.object(forKey: "pasteStackReversed") as? Bool ?? false
        keepPasteStackOpenBetweenPastes = ClipPreferences.current.object(forKey: "keepPasteStackOpenBetweenPastes") as? Bool ?? true
        autoClosePasteStackWhenEmpty = ClipPreferences.current.object(forKey: "autoClosePasteStackWhenEmpty") as? Bool ?? true
        pausePasteStackConsumption = ClipPreferences.current.object(forKey: "pausePasteStackConsumption") as? Bool ?? false
        collapseDuplicatePasteStackItems = ClipPreferences.current.object(forKey: "collapseDuplicatePasteStackItems") as? Bool ?? true
        perAppPasteModes = ClipPreferences.current.object(forKey: "perAppPasteModes") as? [String: String] ?? [:]
        defaultPasteMode = PasteMode(rawValue: ClipPreferences.current.string(forKey: "defaultPasteMode") ?? "") ?? .standard
        let savedTextBytes = ClipPreferences.current.object(forKey: "maxCaptureTextBytes") as? Int ?? 262_144
        let normalizedTextBytes = Self.normalizedCaptureTextBytes(savedTextBytes)
        maxCaptureTextBytes = normalizedTextBytes

        let savedImageBytes = ClipPreferences.current.object(forKey: "maxCaptureImageBytes") as? Int ?? 5_000_000
        let normalizedImageBytes = Self.normalizedCaptureImageBytes(savedImageBytes)
        maxCaptureImageBytes = normalizedImageBytes
        autoOCRCapturedScreenshots = ClipPreferences.current.object(forKey: "autoOCRCapturedScreenshots") as? Bool ?? true
        importMacScreenshots = ClipPreferences.current.object(forKey: "importMacScreenshots") as? Bool ?? false
        if let enabledAt = ClipPreferences.current.object(forKey: "importMacScreenshotsEnabledAt") as? Double, enabledAt > 0 {
            importMacScreenshotsEnabledAt = Date(timeIntervalSince1970: enabledAt)
        } else {
            importMacScreenshotsEnabledAt = nil
        }
        captureOCRLanguage = CaptureOCRLanguage.persistedValue(
            ClipPreferences.current.string(forKey: "captureOCRLanguage") ?? ""
        ) ?? .automatic

        if normalizedTextBytes != savedTextBytes {
            ClipPreferences.current.set(normalizedTextBytes, forKey: "maxCaptureTextBytes")
        }
        if normalizedImageBytes != savedImageBytes {
            ClipPreferences.current.set(normalizedImageBytes, forKey: "maxCaptureImageBytes")
        }
        if !showInDock, !showMenuBarIcon {
            showInDock = true
            ClipPreferences.current.set(true, forKey: "showInDock")
        }
        applyDockVisibility()
    }

    private func applyDockVisibility() {
        // Route through SaneActivationPolicy so XCTest host runs no-op instead of
        // flipping the real SaneClip test-host to .regular (which leaves ghost Dock
        // tiles on the Mini after abrupt test teardown).
        SaneActivationPolicy.applyPolicy(showDockIcon: showInDock)
    }

    // MARK: - Settings Export/Import

    enum SettingsError: Error, LocalizedError {
        case encodingFailed
        case historySaveFailed
        case authenticationRequired
        case decodingFailed
        case invalidFormat

        var errorDescription: String? {
            switch self {
            case .authenticationRequired: "Authenticate to import settings that reduce privacy protection."
            case .historySaveFailed: "Could not save your history. Encryption is unchanged. Check free space and Keychain access, then try again."
            case .encodingFailed: "Could not encode settings"
            case .decodingFailed: "Could not decode settings"
            case .invalidFormat: "Invalid settings file format"
            }
        }
    }

    /// Export all settings to JSON data
    func exportSettings() throws -> Data {
        let settings: [String: Any] = [
            "version": 1, // For future format versioning
            "maxHistorySize": maxHistorySize,
            "openHistoryAtCursor": openHistoryAtCursor,
            "useFloatingHistoryWindow": useFloatingHistoryWindow,
            "showInDock": showInDock,
            "protectPasswords": protectPasswords,
            "requireTouchID": requireTouchID,
            "excludedApps": excludedApps,
            "pasteSound": pasteSound.rawValue,
            "menuBarIcon": menuBarIcon,
            "showMenuBarIcon": showMenuBarIcon,
            "autoExpireHours": autoExpireHours,
            "encryptHistory": encryptHistory,
            "pasteStackReversed": pasteStackReversed,
            "keepPasteStackOpenBetweenPastes": keepPasteStackOpenBetweenPastes,
            "autoClosePasteStackWhenEmpty": autoClosePasteStackWhenEmpty,
            "pausePasteStackConsumption": pausePasteStackConsumption,
            "collapseDuplicatePasteStackItems": collapseDuplicatePasteStackItems,
            "defaultPasteMode": defaultPasteMode.rawValue,
            "perAppPasteModes": perAppPasteModes,
            "maxCaptureTextBytes": maxCaptureTextBytes,
            "maxCaptureImageBytes": maxCaptureImageBytes,
            "autoOCRCapturedScreenshots": autoOCRCapturedScreenshots,
            "importMacScreenshots": importMacScreenshots,
            "captureOCRLanguage": captureOCRLanguage.rawValue,
            // Include clipboard rules
            "rules": [
                "stripTrackingParams": ClipboardRulesManager.shared.stripTrackingParams,
                "autoTrimWhitespace": ClipboardRulesManager.shared.autoTrimWhitespace,
                "normalizeLineEndings": ClipboardRulesManager.shared.normalizeLineEndings,
                "removeDuplicateSpaces": ClipboardRulesManager.shared.removeDuplicateSpaces,
                "lowercaseURLs": ClipboardRulesManager.shared.lowercaseURLs
            ]
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: .prettyPrinted) else {
            throw SettingsError.encodingFailed
        }
        return data
    }

    /// Import settings from JSON data
    func importSettings(from data: Data, authenticate: () async -> Bool) async throws {
        do {
            try importSettings(from: data)
        } catch SettingsError.authenticationRequired {
            guard await authenticate() else { throw SettingsError.authenticationRequired }
            try applySettings(from: data, authenticated: true)
        }
    }

    func importSettings(from data: Data) throws {
        try applySettings(from: data, authenticated: false)
    }

    private func applySettings(from data: Data, authenticated: Bool) throws {
        guard let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SettingsError.decodingFailed
        }

        let removesExclusion = (settings["excludedApps"] as? [String]).map {
            !Set(excludedApps).isSubset(of: $0)
        } ?? false
        let reducesPrivacy = removesExclusion ||
            (requireTouchID && settings["requireTouchID"] as? Bool == false) ||
            (encryptHistory && settings["encryptHistory"] as? Bool == false) ||
            (protectPasswords && settings["protectPasswords"] as? Bool == false)
        guard authenticated || !reducesPrivacy else { throw SettingsError.authenticationRequired }

        // The only fallible change must finish before applying the rest of the file.
        if let value = settings["encryptHistory"] as? Bool {
            try changeHistoryEncryption(value)
        }

        if let value = settings["maxHistorySize"] as? Int {
            maxHistorySize = Self.normalizedMaxHistorySize(value)
        }
        if let value = settings["openHistoryAtCursor"] as? Bool {
            openHistoryAtCursor = value
        }
        if let value = settings["useFloatingHistoryWindow"] as? Bool {
            useFloatingHistoryWindow = value
        }
        if let value = settings["showInDock"] as? Bool {
            showInDock = value
        }
        if let value = settings["protectPasswords"] as? Bool {
            protectPasswords = value
        }
        if let value = settings["requireTouchID"] as? Bool {
            requireTouchID = value
        }
        if let value = settings["excludedApps"] as? [String] {
            excludedApps = value
        }
        if let value = settings["pasteSound"] as? String,
           let sound = PasteSound(rawValue: value) {
            pasteSound = sound
        } else if let value = settings["playSounds"] as? Bool {
            pasteSound = value ? .pop : .off
        }
        if let value = settings["menuBarIcon"] as? String {
            menuBarIcon = value
        }
        if let value = settings["showMenuBarIcon"] as? Bool {
            showMenuBarIcon = value
        }
        if let value = settings["autoExpireHours"] as? Int {
            autoExpireHours = value
        }
        if let value = settings["pasteStackReversed"] as? Bool {
            pasteStackReversed = value
        }
        if let value = settings["keepPasteStackOpenBetweenPastes"] as? Bool {
            keepPasteStackOpenBetweenPastes = value
        }
        if let value = settings["autoClosePasteStackWhenEmpty"] as? Bool {
            autoClosePasteStackWhenEmpty = value
        }
        if let value = settings["pausePasteStackConsumption"] as? Bool {
            pausePasteStackConsumption = value
        }
        if let value = settings["collapseDuplicatePasteStackItems"] as? Bool {
            collapseDuplicatePasteStackItems = value
        }
        if let value = settings["defaultPasteMode"] as? String,
           let mode = PasteMode(rawValue: value) {
            defaultPasteMode = mode
        }
        if let value = settings["perAppPasteModes"] as? [String: String] {
            perAppPasteModes = value
        }
        if let value = settings["maxCaptureTextBytes"] as? Int {
            maxCaptureTextBytes = Self.normalizedCaptureTextBytes(value)
        }
        if let value = settings["maxCaptureImageBytes"] as? Int {
            maxCaptureImageBytes = Self.normalizedCaptureImageBytes(value)
        }
        if let value = settings["autoOCRCapturedScreenshots"] as? Bool {
            autoOCRCapturedScreenshots = value
        }
        if let value = settings["importMacScreenshots"] as? Bool {
            let wasOn = importMacScreenshots
            importMacScreenshots = value
            // Off, then on again, starts from now. Screenshots taken while it was off stay out.
            if value, !wasOn || importMacScreenshotsEnabledAt == nil {
                importMacScreenshotsEnabledAt = Date()
            }
            if !ClipPreferences.isTestHost {
                if value {
                    ScreenshotFolderImporter.shared.startIfNeeded()
                } else {
                    ScreenshotFolderImporter.shared.stop()
                }
            }
        }
        if let value = settings["captureOCRLanguage"] as? String,
           let language = CaptureOCRLanguage.persistedValue(value) {
            captureOCRLanguage = language
        }

        // Apply clipboard rules if present
        if let rules = settings["rules"] as? [String: Any] {
            let rulesManager = ClipboardRulesManager.shared
            if let value = rules["stripTrackingParams"] as? Bool {
                rulesManager.stripTrackingParams = value
            }
            if let value = rules["autoTrimWhitespace"] as? Bool {
                rulesManager.autoTrimWhitespace = value
            }
            if let value = rules["normalizeLineEndings"] as? Bool {
                rulesManager.normalizeLineEndings = value
            }
            if let value = rules["removeDuplicateSpaces"] as? Bool {
                rulesManager.removeDuplicateSpaces = value
            }
            if let value = rules["lowercaseURLs"] as? Bool {
                rulesManager.lowercaseURLs = value
            }
        }
    }

    func pasteMode(for bundleID: String?) -> PasteMode? {
        guard let bundleID,
              let raw = perAppPasteModes[bundleID],
              let mode = PasteMode(rawValue: raw)
        else { return nil }
        return mode
    }

    func setPasteMode(_ mode: PasteMode?, for bundleID: String) {
        var map = perAppPasteModes
        if let mode {
            map[bundleID] = mode.rawValue
        } else {
            map.removeValue(forKey: bundleID)
        }
        perAppPasteModes = map
    }
}
