import AppKit
import CryptoKit
import Darwin
import Foundation
import Observation
import os.log

private let screenshotImportLogger = Logger(subsystem: "com.saneclip.app", category: "ScreenshotImport")

/// Plain status lines for the screenshot folder switch.
enum ScreenshotFolderMessage {
    static let choose = "Choose the folder where macOS saves screenshots. This is asked once."
    static let denied = "SaneClip can't read that folder. Allow access in System Settings, or choose the folder."
    static let missing = "That folder is missing. Choose the folder where macOS saves screenshots."
    static let moved = "macOS is saving screenshots in a different folder. Choose it to keep adding them."
    static let clipboard = "macOS already copies screenshots to the clipboard, so they are saved from there."
    static let tooLarge = "That screenshot is over the image size limit, so it was not added."

    static func watching(_ folderName: String) -> String {
        "New screenshots in \(folderName) are added to history."
    }
}

/// Where macOS writes a still screenshot. `location-screenshot` wins when present.
struct MacScreenshotSettings: Equatable {
    var savesToFile: Bool
    var directory: URL
    /// True only when the screencapture preference named a folder. Shipping builds
    /// are sandboxed and often cannot read it. An unread preference is not a move.
    var locationWasConfigured: Bool

    init(savesToFile: Bool, directory: URL, locationWasConfigured: Bool = false) {
        self.savesToFile = savesToFile
        self.directory = directory
        self.locationWasConfigured = locationWasConfigured
    }

    static func current(home: URL? = nil) -> MacScreenshotSettings {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.screencapture") ?? [:]
        let target = (domain["target-screenshot"] as? String) ?? (domain["target"] as? String) ?? "file"
        let location = (domain["location-screenshot"] as? String) ?? (domain["location"] as? String)
        let configured = !(location ?? "").isEmpty
        let base = home ?? realHomeDirectory()
        let directory: URL = if let location, !location.isEmpty {
            expandedLocation(location, home: base)
        } else {
            base.appendingPathComponent("Desktop", isDirectory: true)
        }
        return MacScreenshotSettings(
            savesToFile: target.lowercased() != "clipboard",
            directory: directory,
            locationWasConfigured: configured
        )
    }

    /// `homeDirectoryForCurrentUser` is the app container inside the sandbox.
    static func realHomeDirectory() -> URL {
        if let path = getpwuid(getuid())?.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private static func expandedLocation(_ location: String, home: URL) -> URL {
        if location == "~" { return home }
        if location.hasPrefix("~/") {
            return home.appendingPathComponent(String(location.dropFirst(2)), isDirectory: true)
        }
        return URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
    }
}

/// Hashes of screenshot files already kept, and of the last few clipboard images.
/// A hand copy of the same bytes stays one clip. Only hashes are stored.
@MainActor
enum ScreenshotDigestStore {
    private static var screenshotOrder: [String] = []
    private static var screenshotDigests: Set<String> = []
    private static var recentClipboard: [String] = []
    /// Handled files created strictly before this date are not read again.
    private static var settledBefore: Date?
    /// Digests still needed for files at or after `settledBefore`.
    private static var boundary: [String] = []
    /// File digest to the history item it became, so a deleted clip can be copied again.
    private static var itemIDs: [String: String] = [:]
    private static var loaded = false
    private static let persistedKey = "importedScreenshotDigests"
    private static let settledKey = "importedScreenshotSettledBefore"
    private static let boundaryKey = "importedScreenshotBoundaryDigests"
    private static let itemKey = "importedScreenshotItemIDs"

    static func resetForTests() {
        screenshotOrder.removeAll()
        screenshotDigests.removeAll()
        recentClipboard.removeAll()
        settledBefore = nil
        boundary.removeAll()
        itemIDs.removeAll()
        loaded = true
        ClipPreferences.current.removeObject(forKey: persistedKey)
        ClipPreferences.current.removeObject(forKey: settledKey)
        ClipPreferences.current.removeObject(forKey: boundaryKey)
        ClipPreferences.current.removeObject(forKey: itemKey)
    }

    /// Drops the rolling digest list. The settled date and its boundary digests stay.
    static func evictRollingDigestsForTests() {
        load()
        screenshotOrder.removeAll()
        screenshotDigests.removeAll()
        ClipPreferences.current.set([String](), forKey: persistedKey)
    }

    static func isSettled(_ created: Date) -> Bool {
        load()
        guard let settledBefore else { return false }
        return created < settledBefore
    }

    static func rememberScreenshot(_ data: Data) {
        load()
        let digest = Self.digest(data)
        guard screenshotDigests.insert(digest).inserted else { return }
        screenshotOrder.append(digest)
        while screenshotOrder.count > 200 {
            screenshotDigests.remove(screenshotOrder.removeFirst())
        }
        ClipPreferences.current.set(screenshotOrder, forKey: persistedKey)
    }

    /// Hold the file digest before text reading so a second event cannot add another clip.
    static func reserve(_ data: Data) {
        rememberScreenshot(data)
    }

    static func release(_ data: Data) {
        load()
        let digest = Self.digest(data)
        screenshotDigests.remove(digest)
        screenshotOrder.removeAll { $0 == digest }
        boundary.removeAll { $0 == digest }
        itemIDs.removeValue(forKey: digest)
        ClipPreferences.current.set(screenshotOrder, forKey: persistedKey)
        ClipPreferences.current.set(boundary, forKey: boundaryKey)
        ClipPreferences.current.set(itemIDs, forKey: itemKey)
    }

    static func rememberItem(_ data: Data, id: UUID) {
        load()
        itemIDs[digest(data)] = id.uuidString
        ClipPreferences.current.set(itemIDs, forKey: itemKey)
    }

    /// Nil when this file was never tied to a clip. False when that clip is gone.
    static func clipIsStillInHistory(_ data: Data?, historyIDs: Set<UUID>) -> Bool? {
        guard let data, !data.isEmpty else { return nil }
        load()
        guard let raw = itemIDs[digest(data)], let id = UUID(uuidString: raw) else { return nil }
        return historyIDs.contains(id)
    }

    /// Record a handled file. When nothing older is still unfinished, later scans skip what came before it.
    static func rememberHandledFile(_ data: Data, created: Date, canAdvance: Bool) {
        rememberScreenshot(data)
        load()
        let digest = Self.digest(data)
        if canAdvance, settledBefore == nil || created > settledBefore! {
            boundary = [digest]
            settledBefore = created
        } else if !boundary.contains(digest) {
            boundary.append(digest)
            while boundary.count > 200 {
                boundary.removeFirst()
            }
        }
        ClipPreferences.current.set(boundary, forKey: boundaryKey)
        if let settledBefore {
            ClipPreferences.current.set(settledBefore.timeIntervalSince1970, forKey: settledKey)
        }
    }

    static func rememberRecentClipboard(_ data: Data?) {
        guard let data, !data.isEmpty else { return }
        let digest = Self.digest(data)
        recentClipboard.removeAll { $0 == digest }
        recentClipboard.append(digest)
        if recentClipboard.count > 8 {
            recentClipboard.removeFirst(recentClipboard.count - 8)
        }
    }

    static func isKnownScreenshot(_ data: Data?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        load()
        let digest = digest(data)
        return screenshotDigests.contains(digest) || boundary.contains(digest)
    }

    static func matchesRecentClipboard(_ data: Data) -> Bool {
        recentClipboard.contains(digest(data))
    }

    private static func load() {
        guard !loaded else { return }
        loaded = true
        let saved = ClipPreferences.current.stringArray(forKey: persistedKey) ?? []
        screenshotOrder = saved
        screenshotDigests = Set(saved)
        boundary = ClipPreferences.current.stringArray(forKey: boundaryKey) ?? []
        if let savedItems = ClipPreferences.current.dictionary(forKey: itemKey) as? [String: String] {
            itemIDs = savedItems
        }
        if let stamp = ClipPreferences.current.object(forKey: settledKey) as? Double, stamp > 0 {
            settledBefore = Date(timeIntervalSince1970: stamp)
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Adds macOS screenshot files to history. The screen-capture marker is the gate.
///
/// macOS writes `com.apple.metadata:kMDItemIsScreenCapture` on the finished file
/// (the same flag Finder and Spotlight read as `kMDItemIsScreenCapture`). A file
/// event that arrives before that marker, or before the bytes decode, is left
/// for the next write or attribute event. The file stays where macOS put it.
@MainActor
@Observable
final class ScreenshotFolderImporter {
    static let shared = ScreenshotFolderImporter()

    private(set) var statusMessage: String?
    var sandboxedOverride: Bool?
    var presentsPanel = !ClipPreferences.isTestHost
    /// Test seam. Production lists the directory.
    var directoryListing: (URL) throws -> [URL] = { url in
        try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey, .fileSizeKey]
        )
    }

    /// Test seam. Runs after the file is reserved and before it is added.
    var beforeAdd: (@MainActor () async -> Void)?

    private let watchFiles: Bool
    private var watchedFolder: URL?
    private var acceptsFiles = false
    private var securityScoped = false
    private var isolatedFolderOverride: URL?
    private var receiptURL: URL?
    /// Isolated proof only. Written once the folder watch is armed.
    private var readyURL: URL?
    private var preferencesSource: DispatchSourceFileSystemObject?
    private var activationObserver: NSObjectProtocol?
    private var folderWatch: FolderWatch?
    /// Creation dates of screenshot files that are not finished yet.
    private var pendingCreation: [String: Date] = [:]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tif", "tiff", "gif", "heic", "pdf", "bmp"
    ]
    private static let markerName = "com.apple.metadata:kMDItemIsScreenCapture"
    private static let bookmarkKey = "screenshotFolderBookmark"

    var isSandboxed: Bool {
        if let sandboxedOverride { return sandboxedOverride }
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    var offersFolderChoice: Bool {
        guard SettingsModel.shared.importMacScreenshots else { return false }
        if isSandboxed { return true }
        return statusMessage == ScreenshotFolderMessage.denied
            || statusMessage == ScreenshotFolderMessage.missing
            || statusMessage == ScreenshotFolderMessage.moved
            || statusMessage == ScreenshotFolderMessage.choose
    }

    init(watchFiles: Bool = true) {
        self.watchFiles = watchFiles
    }

    func startIfNeeded() {
        applyIsolatedOverrides()
        guard SettingsModel.shared.importMacScreenshots else { return }
        if ClipPreferences.isTestHost, isolatedFolderOverride == nil { return }
        if SettingsModel.shared.importMacScreenshotsEnabledAt == nil {
            SettingsModel.shared.importMacScreenshotsEnabledAt = Date()
        }
        if let isolatedFolderOverride {
            begin(folder: isolatedFolderOverride, scanExisting: true)
            return
        }
        refresh(MacScreenshotSettings.current(), scanExisting: true)
    }

    func userSetEnabled(_ on: Bool) {
        if !on {
            stop()
            statusMessage = nil
            return
        }
        SettingsModel.shared.importMacScreenshotsEnabledAt = Date()
        if isSandboxed, resolvedBookmark() == nil {
            statusMessage = ScreenshotFolderMessage.choose
            if presentsPanel { chooseFolder() }
            return
        }
        startIfNeeded()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = ScreenshotFolderMessage.choose
        let suggested = MacScreenshotSettings.current().directory
        if FileManager.default.fileExists(atPath: suggested.path) {
            panel.directoryURL = suggested
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            statusMessage = ScreenshotFolderMessage.choose
            return
        }
        saveBookmark(url)
        SettingsModel.shared.importMacScreenshots = true
        if SettingsModel.shared.importMacScreenshotsEnabledAt == nil {
            SettingsModel.shared.importMacScreenshotsEnabledAt = Date()
        }
        begin(folder: url, securityScope: true, scanExisting: true)
    }

    func stop() {
        stopWatchingFolder()
        preferencesSource?.cancel()
        preferencesSource = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    /// Drop the folder watch only. Preference and activation observers stay, so a
    /// missing folder or a clipboard target can recover without a relaunch.
    private func stopWatchingFolder() {
        acceptsFiles = false
        folderWatch?.stop()
        folderWatch = nil
        if securityScoped {
            watchedFolder?.stopAccessingSecurityScopedResource()
        }
        securityScoped = false
        watchedFolder = nil
        pendingCreation.removeAll()
    }

    /// Point the watcher at a folder. Used by tests and by the location refresh.
    func begin(folder: URL, securityScope: Bool = false, scanExisting: Bool = false) {
        stopWatchingFolder()
        let folder = folder.standardizedFileURL
        if !FileManager.default.fileExists(atPath: folder.path) {
            statusMessage = ScreenshotFolderMessage.missing
            return
        }
        if securityScope {
            securityScoped = folder.startAccessingSecurityScopedResource()
        }
        do {
            _ = try directoryListing(folder)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            statusMessage = ScreenshotFolderMessage.missing
            if securityScoped { folder.stopAccessingSecurityScopedResource() }
            securityScoped = false
            return
        } catch {
            statusMessage = ScreenshotFolderMessage.denied
            if securityScoped { folder.stopAccessingSecurityScopedResource() }
            securityScoped = false
            screenshotImportLogger.error("Screenshot folder is not readable")
            return
        }
        watchedFolder = folder
        acceptsFiles = true
        statusMessage = ScreenshotFolderMessage.watching(folder.lastPathComponent)
        guard watchFiles else { return }
        let watch = FolderWatch()
        guard watch.start(folder: folder, onChange: { [weak self] in
            self?.scan()
        }) else {
            acceptsFiles = false
            if securityScoped { folder.stopAccessingSecurityScopedResource() }
            securityScoped = false
            watchedFolder = nil
            statusMessage = ScreenshotFolderMessage.denied
            screenshotImportLogger.error("Screenshot folder is not readable")
            return
        }
        folderWatch = watch
        armObservers()
        if scanExisting { scan() }
        writeReady()
    }

    func clearStatusForPreview() {
        statusMessage = nil
    }

    func refresh(_ settings: MacScreenshotSettings, scanExisting: Bool = false) {
        guard isolatedFolderOverride == nil else { return }
        guard SettingsModel.shared.importMacScreenshots else { return }
        armObservers()
        if !settings.savesToFile {
            stopWatchingFolder()
            statusMessage = ScreenshotFolderMessage.clipboard
            return
        }
        if isSandboxed {
            refreshSandboxed(settings, scanExisting: scanExisting)
            return
        }
        let next = settings.directory.standardizedFileURL
        if let watchedFolder, watchedFolder.standardizedFileURL.path == next.path, acceptsFiles {
            if scanExisting { scan() }
            return
        }
        if let watchedFolder, watchedFolder.standardizedFileURL.path != next.path,
           !FileManager.default.fileExists(atPath: next.path) {
            stopWatchingFolder()
            statusMessage = ScreenshotFolderMessage.moved
            return
        }
        begin(folder: next, scanExisting: scanExisting)
    }

    /// The bookmarked folder is the one the person chose. "Moved" is used only when
    /// the screencapture preference was actually read and names a different folder.
    private func refreshSandboxed(_ settings: MacScreenshotSettings, scanExisting: Bool) {
        guard let bookmarked = resolvedBookmark() else {
            statusMessage = ScreenshotFolderMessage.choose
            return
        }
        if settings.locationWasConfigured,
           bookmarked.standardizedFileURL.path != settings.directory.standardizedFileURL.path {
            stopWatchingFolder()
            statusMessage = ScreenshotFolderMessage.moved
            return
        }
        let bookmarkPath = bookmarked.standardizedFileURL.path
        if watchedFolder?.standardizedFileURL.path == bookmarkPath, acceptsFiles {
            if scanExisting { scan() }
            return
        }
        begin(folder: bookmarked, securityScope: true, scanExisting: scanExisting)
    }

    func consider(_ url: URL, manager: ClipboardManager) async {
        guard acceptsFiles, SettingsModel.shared.importMacScreenshots else { return }
        guard !manager.isCapturePaused else { return }
        guard let watchedFolder else { return }
        let file = url.standardizedFileURL
        guard file.deletingLastPathComponent().standardizedFileURL.path == watchedFolder.standardizedFileURL.path else {
            return
        }
        guard Self.imageExtensions.contains(file.pathExtension.lowercased()) else { return }
        guard let created = creationDate(of: file) else { return }
        let cutoff = SettingsModel.shared.importMacScreenshotsEnabledAt ?? .distantFuture
        guard created >= cutoff else { return }
        if ScreenshotDigestStore.isSettled(created) { return }
        guard hasScreenCaptureMarker(file) else {
            watchAgain(file, manager: manager)
            return
        }
        guard let data = completeFileData(at: file), let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else {
            notePending(file, created: created)
            watchAgain(file, manager: manager)
            return
        }
        clearPending(file)
        let probe = ClipboardItem(content: .image(image), sourceAppName: ClipboardManager.captureSourceAppName)
        let inHistory = manager.history.contains { $0.contentHash == probe.contentHash }
        let recent = ScreenshotDigestStore.matchesRecentClipboard(data)
        if ScreenshotDigestStore.isKnownScreenshot(data) || recent || inHistory {
            if recent || inHistory {
                noteHandled(data, created: created)
            }
            return
        }
        ScreenshotDigestStore.reserve(data)
        if let hook = beforeAdd {
            beforeAdd = nil
            await hook()
        }
        let ocr = await CaptureOCRService().screenshotText(
            in: image,
            isPro: manager.licenseService?.isPro == true
        )
        guard acceptsFiles, SettingsModel.shared.importMacScreenshots, !manager.isCapturePaused else {
            ScreenshotDigestStore.release(data)
            return
        }
        do {
            try manager.importCapturedImage(
                image,
                sourceAppName: ClipboardManager.captureSourceAppName,
                ocrText: ocr,
                placeOnClipboard: false
            )
            if let item = manager.history.first {
                ScreenshotDigestStore.rememberItem(data, id: item.id)
            }
        } catch ClipboardManager.CaptureImportError.imageTooLarge {
            statusMessage = ScreenshotFolderMessage.tooLarge
            noteHandled(data, created: created)
            return
        } catch {
            screenshotImportLogger.error("Screenshot was not added to history")
            ScreenshotDigestStore.release(data)
            return
        }
        if let tiff = image.tiffRepresentation {
            ScreenshotDigestStore.rememberRecentClipboard(tiff)
        }
        noteHandled(data, created: created)
        statusMessage = ScreenshotFolderMessage.watching(watchedFolder.lastPathComponent)
        writeReceipt(bytes: data.count)
    }

    private func watchAgain(_ file: URL, manager: ClipboardManager) {
        folderWatch?.watchFile(file) { [weak self] in
            Task { @MainActor in await self?.consider(file, manager: manager) }
        }
    }

    private func notePending(_ url: URL, created: Date) {
        pendingCreation[url.path] = created
    }

    private func clearPending(_ url: URL) {
        pendingCreation.removeValue(forKey: url.path)
    }

    private func noteHandled(_ data: Data, created: Date) {
        let oldestPending = pendingCreation.values.min()
        let canAdvance = oldestPending == nil || created < oldestPending!
        ScreenshotDigestStore.rememberHandledFile(data, created: created, canAdvance: canAdvance)
    }

    private func scan() {
        guard let watchedFolder, let manager = ClipboardManager.shared else { return }
        let files: [URL]
        do {
            files = try directoryListing(watchedFolder)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            stopWatchingFolder()
            statusMessage = ScreenshotFolderMessage.missing
            return
        } catch {
            stopWatchingFolder()
            statusMessage = ScreenshotFolderMessage.denied
            return
        }
        let ordered = files.sorted { lhs, rhs in
            (creationDate(of: lhs) ?? .distantFuture) < (creationDate(of: rhs) ?? .distantFuture)
        }
        Task { @MainActor in
            for file in ordered {
                await self.consider(file, manager: manager)
            }
        }
    }

    private func applyIsolatedOverrides() {
        guard ClipboardManager.isIsolatedAIQAModeEnabled() else { return }
        let env = ProcessInfo.processInfo.environment
        if let path = env["SANECLIP_SCREENSHOT_RECEIPT"], !path.isEmpty {
            receiptURL = URL(fileURLWithPath: path)
        }
        if let path = env["SANECLIP_SCREENSHOT_READY"], !path.isEmpty {
            readyURL = URL(fileURLWithPath: path)
        }
        if env["SANECLIP_IMPORT_SCREENSHOTS"] == "1" {
            SettingsModel.shared.importMacScreenshots = true
            if SettingsModel.shared.importMacScreenshotsEnabledAt == nil {
                SettingsModel.shared.importMacScreenshotsEnabledAt = Date()
            }
        }
        if let folder = env["SANECLIP_SCREENSHOT_FOLDER"], !folder.isEmpty {
            isolatedFolderOverride = URL(fileURLWithPath: folder, isDirectory: true)
        }
    }

    private func armObservers() {
        guard watchFiles else { return }
        if preferencesSource == nil { watchPreferences() }
        watchActivation()
    }

    private func watchPreferences() {
        preferencesSource?.cancel()
        let plist = MacScreenshotSettings.realHomeDirectory()
            .appendingPathComponent("Library/Preferences/com.apple.screencapture.plist")
        let fd = open(plist.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib],
            queue: .main
        )
        arm(source, fd: fd) { [weak self] in
            self?.refresh(MacScreenshotSettings.current(), scanExisting: true)
        }
        preferencesSource = source
    }

    private func watchActivation() {
        guard activationObserver == nil else { return }
        let hop = MainHop { [weak self] in
            self?.refresh(MacScreenshotSettings.current(), scanExisting: true)
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            hop.fire()
        }
    }

    private func resolvedBookmark() -> URL? {
        guard let data = ClipPreferences.current.data(forKey: Self.bookmarkKey) else { return nil }
        if let url = resolveBookmark(data, options: [.withSecurityScope]) { return url }
        return resolveBookmark(data, options: [])
    }

    private func resolveBookmark(_ data: Data, options: URL.BookmarkResolutionOptions) -> URL? {
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            return nil
        }
        if stale {
            let accessing = url.startAccessingSecurityScopedResource()
            if saveBookmark(url) == nil {
                screenshotImportLogger.error("Screenshot folder bookmark was not saved")
            }
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        return url
    }

    @discardableResult
    private func saveBookmark(_ url: URL) -> Data? {
        let data = (try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )) ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
        if let data {
            ClipPreferences.current.set(data, forKey: Self.bookmarkKey)
        }
        return data
    }

    private func creationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
    }

    private func hasScreenCaptureMarker(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            let length = getxattr(path, Self.markerName, nil, 0, 0, 0)
            guard length > 0 else { return false }
            var bytes = [UInt8](repeating: 0, count: length)
            let read = bytes.withUnsafeMutableBytes { raw in
                getxattr(path, Self.markerName, raw.baseAddress, length, 0, 0)
            }
            guard read > 0 else { return true }
            let data = Data(bytes.prefix(read))
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            if let flag = plist as? Bool {
                return flag
            }
            if let number = plist as? NSNumber {
                return number.boolValue
            }
            return true
        }
    }

    /// The bytes are one complete file: the size does not change while they are read.
    private func completeFileData(at url: URL) -> Data? {
        guard let before = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, before > 0 else { return nil }
        guard let data = try? Data(contentsOf: url), data.count == before else { return nil }
        guard let after = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, after == before else { return nil }
        return data
    }

    private func writeReceipt(bytes: Int) {
        guard let receiptURL else { return }
        let payload = "{\"imported\":1,\"bytes\":\(bytes),\"marker\":true}\n"
        try? payload.write(to: receiptURL, atomically: true, encoding: .utf8)
    }

    private func writeReady() {
        guard let readyURL else { return }
        try? "watching\n".write(to: readyURL, atomically: true, encoding: .utf8)
    }
}

/// The file sources run on the main queue. The hop is how a sendable event
/// closure reaches MainActor state. The cancel handler closes the descriptor.
private final class MainHop: @unchecked Sendable {
    nonisolated(unsafe) private let body: @MainActor () -> Void

    @MainActor
    init(_ body: @escaping @MainActor () -> Void) {
        self.body = body
    }

    nonisolated func fire() {
        MainActor.assumeIsolated(body)
    }
}

@MainActor
private func arm(
    _ source: DispatchSourceFileSystemObject,
    fd: Int32,
    body: @escaping @MainActor () -> Void
) {
    let hop = MainHop(body)
    source.setCancelHandler { close(fd) }
    source.setEventHandler { hop.fire() }
    source.resume()
}

/// Directory and per-file events. Attribute events cover the marker being added
/// after the first create event. The cancel handler closes the descriptor.
@MainActor
private final class FolderWatch {
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSources: [String: DispatchSourceFileSystemObject] = [:]
    private var fileOrder: [String] = []

    @discardableResult
    func start(folder: URL, onChange: @escaping @MainActor () -> Void) -> Bool {
        stop()
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib, .extend],
            queue: .main
        )
        arm(source, fd: fd, body: onChange)
        directorySource = source
        return true
    }

    func watchFile(_ url: URL, onChange: @escaping @MainActor () -> Void) {
        let key = url.path
        guard fileSources[key] == nil else { return }
        let fd = open(key, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: .main
        )
        arm(source, fd: fd, body: onChange)
        fileSources[key] = source
        fileOrder.append(key)
        while fileOrder.count > 20 {
            let oldest = fileOrder.removeFirst()
            fileSources.removeValue(forKey: oldest)?.cancel()
        }
    }

    func stop() {
        directorySource?.cancel()
        directorySource = nil
        for source in fileSources.values { source.cancel() }
        fileSources.removeAll()
        fileOrder.removeAll()
    }
}
