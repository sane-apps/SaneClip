import AppKit
#if ENABLE_SYNC
    import CloudKit
#endif
import Foundation
@testable import SaneClip
import SaneUI
import SwiftUI
import Testing

/// Faults that could destroy or change a customer's saved clips. See DataSafetyRegressionTests for baseline comparisons.
/// Every file is in a folder made for the test. No test reads the clips of the person at this Mac.
@Suite("Customer data safety", .serialized)
@MainActor
struct DataSafetyTests {
    private struct EmptyKeychain: KeychainServiceProtocol {
        func bool(forKey _: String) throws -> Bool? { nil }
        func string(forKey _: String) throws -> String? { nil }
        func set(_: Bool, forKey _: String) throws {}
        func set(_: String, forKey _: String) throws {}
        func delete(_: String) throws {}
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let limit = SettingsModel.shared.maxHistorySize
        let encrypted = SettingsModel.shared.encryptHistory
        defer {
            SettingsModel.shared.maxHistorySize = limit
            SettingsModel.shared.encryptHistory = encrypted
        }
        try body(folder)
    }

    private func manager(in folder: URL, load: Bool = true) -> ClipboardManager {
        let manager = ClipboardManager(
            startMonitoring: false, loadPersistedState: load, persistenceEnabled: true, storageDirectory: folder
        )
        manager.isFirstSyncUploadPending = { false }
        manager.pendingSyncUploadIDs = { [] }
        return manager
    }

    private func expiredTrial() throws -> LicenseService {
        let suite = "tests.saneclip.safety.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Date().addingTimeInterval(-15 * 86400).timeIntervalSince1970, forKey: "test.trial.started_at")
        let license = LicenseService(
            appName: "SaneClip",
            checkoutURL: try #require(URL(string: "https://saneclip.com")),
            keychain: EmptyKeychain(),
            proTrial: .init(storageKeyPrefix: "test.trial"),
            userDefaults: defaults
        )
        license.checkCachedLicense()
        try #require(license.hasExpiredProTrial)
        try #require(!license.isPro)
        return license
    }

    private func pro() throws -> LicenseService {
        setenv("SANEAPPS_FORCE_PRO_MODE", "1", 1)
        defer { unsetenv("SANEAPPS_FORCE_PRO_MODE") }
        let license = LicenseService(
            appName: "SaneClip", checkoutURL: try #require(URL(string: "https://saneapps.com")), proTrial: nil
        )
        license.checkCachedLicense()
        try #require(license.isPro)
        return license
    }

    private func png(width: Int, height: Int, marked: Bool = false) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        // Filled in two strokes: setting each pixel takes over a minute for one 640 x 480 picture.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        if marked {
            // Only the rows stored last, so the start of the file matches a plain picture of the same size.
            NSColor.systemRed.setFill()
            NSRect(x: 0, y: height / 2 + 1, width: width, height: height - height / 2 - 1).fill()
        }
        NSGraphicsContext.current?.flushGraphics()
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func texts(_ items: [ClipboardItem]) -> [String] {
        items.map { if case let .text(text) = $0.content { text } else { "[picture]" } }
    }

    private func pictureFiles(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path)) ?? [])
    }

    @Test("Only production uses standard pins and scratch tests require private defaults")
    func pinPreferencesStaySeparated() throws {
        let suite = "tests.pin-domain." + UUID().uuidString
        let privateStore = try #require(UserDefaults(suiteName: suite))
        defer { privateStore.removePersistentDomain(forName: suite) }
        for hosted in [false, true] {
            for scratch in [false, true] {
                for isolated in [false, true] {
                    for injected: UserDefaults? in [nil, privateStore, UserDefaults.standard] {
                        let selected = ClipboardManager.pinPreferences(
                            testHost: hosted, scratch: scratch, isolated: isolated, injected: injected
                        )
                        if !hosted && !scratch && !isolated {
                            #expect(selected === UserDefaults.standard)
                        } else if hosted && scratch && !isolated && injected === privateStore {
                            #expect(selected === privateStore)
                        } else {
                            #expect(selected == nil)
                        }
                    }
                }
            }
        }
    }

    @Test("2.3.29 plain and encrypted customer data survives expiry, save and reopen")
    func upgradeFrom2329() throws {
        try #require(ClipPreferences.isTestHost && ClipPreferences.isIsolated)
        let account = KeychainHelper.historyEncryptionKeyAccount
        let saved = KeychainHelper.load(account: account)
        let defaults = ClipPreferences.current
        let keys = ["openHistoryAtCursor", "rule.autoTrimWhitespace", "encryptHistory"]
        let prior = keys.map { defaults.object(forKey: $0) }
        defer {
            KeychainHelper.delete(account: account)
            if let saved { KeychainHelper.save(data: saved, account: account) }
            for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) }
        }
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fixtures/upgrade2329")
        for variant in ["plain", "sealed"] {
            try withFolder { scratch in
                let folder = scratch.appendingPathComponent(variant)
                try FileManager.default.copyItem(at: base.appendingPathComponent(variant), to: folder)
                func bytes(_ path: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(path)) }
                let prefs = try #require(try JSONSerialization.jsonObject(with: bytes("prefs.json")) as? [String: Any])
                let name = "tests.pins." + UUID().uuidString
                let pins = try #require(UserDefaults(suiteName: name))
                defer { pins.removePersistentDomain(forName: name) }
                pins.setPersistentDomain(prefs, forName: name)
                for key in keys { defaults.set(prefs[key], forKey: key) }
                let encrypted = variant == "sealed"
                let original = try bytes("history.json")
                @MainActor func openHistory() -> ClipboardManager {
                    ClipboardManager(startMonitoring: false, storageDirectory: folder, testPinDefaults: pins)
                }
                SettingsModel.shared.encryptHistory = encrypted
                if encrypted {
                    KeychainHelper.delete(account: account)
                    let locked = openHistory()
                    try #require(locked.unreadableHistory != nil)
                    locked.history.append(ClipboardItem(content: .text("temporary")))
                    locked.saveHistory()
                    #expect(locked.historySaveCount == 0)
                    #expect(try bytes("history.json") == original)
                    #expect(!KeychainHelper.exists(account: account))
                    try #require(KeychainHelper.save(data: Data(0..<32), account: account))
                }
                let json = encrypted ? try HistoryEncryption.decrypt(original) : original
                let rows = try JSONDecoder().decode([SavedClipboardItem].self, from: json)
                try #require(rows.count == 75)
                let expectedPins = [71, 6, 0].map { rows[$0].id }
                let snippets = try JSONDecoder().decode([Snippet].self, from: bytes("snippets.json"))
                try #require(snippets.count == 1 && snippets[0].template == "Hello {{name}}")
                let files = try ["images", "thumbnails"].flatMap { part in
                    try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(part), includingPropertiesForKeys: nil)
                }.map { ($0, try Data(contentsOf: $0)) }
                try #require(files.count == 4)
                for pass in 0...1 {
                    let settings = SettingsModel()
                    #expect(settings.openHistoryAtCursor && settings.encryptHistory == encrypted)
                    #expect(ClipboardRulesManager.shared.autoTrimWhitespace)
                    let manager = openHistory()
                    manager.licenseService = try expiredTrial()
                    try #require(manager.history.count == 75)
                    #expect(manager.pinnedItems.map(\.id) == expectedPins)
                    for (i, item) in manager.history.enumerated() {
                        #expect(item.id == rows[i].id && item.title == "Title \(i)")
                        #expect(item.timestamp == Date(timeIntervalSince1970: 1780000000 - Double(i)))
                        #expect(item.sourceAppName == "Fixture" && item.sourceAppBundleID == "example.fixture")
                        #expect(item.pasteCount == 3 && item.tags == ["One", "Two"])
                        #expect(item.note == "Saved note" && item.collection == "Archive")
                        if i == 5 || i == 71 {
                            let image = try #require(manager.fullResolutionImage(for: item))
                            #expect(image.size.width > 200 && item.ocrText == "Picture")
                        } else {
                            guard case let .text(text) = item.content else {
                                Issue.record("Missing text at \(i)")
                                continue
                            }
                            #expect(text == "Item \(i)")
                        }
                    }
                    for (path, data) in files { #expect(try Data(contentsOf: path) == data) }
                    let store = SnippetManager(isolated: false, storageDirectory: folder)
                    #expect(store.snippets == snippets)
                    if pass == 0 {
                        store.update(snippets[0])
                        let saves = manager.historySaveCount
                        manager.saveHistory()
                        #expect(manager.historySaveCount == saves + 1)
                        #expect(try HistoryEncryption.isEncrypted(bytes("history.json")) == encrypted)
                    }
                }
            }
        }
        try NonBlockingKeychainServiceTests().paidCacheSurvivesUpgradeAndUnavailableKeychain()
    }

    // MARK: - C1

    @Test("Basic keeps the newest picture when all 50 older clips are pinned")
    func basicKeepsNewestPicture() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 0
            let manager = manager(in: folder)
            manager.licenseService = try expiredTrial()
            let pins = (0 ..< 50).map { ClipboardItem(content: .text("Pin \($0)")) }
            manager.history = pins
            manager.pinnedItems = pins
            let image = try #require(NSImage(data: png(width: 40, height: 30)))
            let copy = ClipboardItem(content: .image(image))
            manager.addItemFromService(copy)
            #expect(manager.history.count == 51)
            #expect(manager.history.map(\.id) == [copy.id] + pins.map(\.id))
            #expect(pictureFiles(in: folder).contains("\(copy.id).png"))
        }
    }

    @Test("Resolved App Store Basic skips the oldest pin and replaces only one clip")
    func resolvedStoreBasic() throws {
        let store = LicenseService(appName: "SaneClip", purchaseBackend: .appStore(productID: "test"))
        let key = "SANEAPPS_FORCE_FREE_MODE"
        let previous = ProcessInfo.processInfo.environment[key]
        do {
            setenv(key, "1", 1)
            defer {
                if let previous { setenv(key, previous, 1) } else { unsetenv(key) }
            }
            store.checkCachedLicense()
        }
        try #require(store.usesAppStorePurchase && store.hasCompletedPurchaseStateRefresh && !store.isPro)
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 0
            let manager = manager(in: folder)
            manager.licenseService = store
            let old = (0 ..< 75).map { ClipboardItem(content: .text("Sample \($0)")) }
            manager.history = old
            manager.pinnedItems = [old[74]]
            let copy = ClipboardItem(content: .text("New"))
            manager.addItemFromService(copy)
            let expected = [copy.id] + old.prefix(73).map(\.id) + [old[74].id]
            #expect(manager.history.map(\.id) == expected)
            #expect(manager.pinnedItems.map(\.id) == [old[74].id])
        }
    }

    @Test("C1: trial expiry keeps 75 clips, then replaces only the oldest unpinned clip")
    func expiredTrialLimitsGrowth() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 0
            let first = manager(in: folder)
            first.licenseService = try pro()
            let now = Date()
            first.history = try (0 ..< 75).map { index in
                let date = now.addingTimeInterval(Double(-index))
                // Pictures at the old end, where a cut to 50 deletes them.
                guard index >= 70 else { return ClipboardItem(content: .text("Sample \(index)"), timestamp: date) }
                let picture = try #require(NSImage(data: png(width: 40 + index, height: 30)))
                return ClipboardItem(content: .image(picture), timestamp: date)
            }
            first.saveHistory()
            let ids = first.history.map(\.id)
            let pictures = pictureFiles(in: folder)
            #expect(pictures.count == 5)

            // The trial ends with the app open.
            first.licenseService = try expiredTrial()
            first.checkClipboardForTesting()
            #expect(first.history.map(\.id) == ids)
            #expect(pictureFiles(in: folder) == pictures)

            // Exercise the manager independently of the trial-ended window at launch.
            let second = manager(in: folder)
            second.licenseService = try expiredTrial()
            second.checkClipboardForTesting()
            #expect(second.history.map(\.id) == ids)
            second.pinnedItems = [try #require(second.history.last)]
            let newClip = ClipboardItem(content: .text("Copied after the trial"))
            second.addItemFromService(newClip)
            var expected = ids
            let evicted = expected.remove(at: 73)
            expected.insert(newClip.id, at: 0)
            #expect(second.history.map(\.id) == expected)
            #expect(second.pinnedItems.map(\.id) == [ids[74]])
            second.licenseService = try pro()
            second.checkClipboardForTesting()
            #expect(second.history.map(\.id) == expected)
            #expect(pictureFiles(in: folder) == pictures.subtracting(["\(evicted).png"]))
        }
    }

    @Test("C1: only a tier the customer really has sets the limit for a new clip")
    func limitForNewClipFollowsTheRealTier() {
        func limit(_ chosen: Int, pro: Bool, basicTier: Bool, uploading: Bool = false, count: Int) -> Int? {
            ClipboardManager.limitForNewClip(
                chosen: chosen, isPro: pro, hasBasicTier: basicTier, isFirstUploadPending: uploading, countBefore: count
            )
        }
        // Pro: the chosen limit.
        #expect(limit(100, pro: true, basicTier: true, count: 300) == 100)
        #expect(limit(0, pro: true, basicTier: true, count: 300) == nil)
        // App Store Basic: 50, but a lapsed purchase with 800 clips loses one per copy, never 750 at once.
        #expect(limit(500, pro: false, basicTier: true, count: 20) == 50)
        #expect(limit(500, pro: false, basicTier: true, count: 800) == 800)
        // Setapp keeps the chosen limit.
        #expect(limit(500, pro: false, basicTier: false, count: 75) == 500)
        #expect(limit(0, pro: false, basicTier: false, count: 75) == nil)
        #expect(limit(50, pro: true, basicTier: false, uploading: true, count: 120) == 120)
    }

    @Test("C1: the customer's own smaller limit still trims, and raising it does not")
    func loweringTheLimitTrims() throws {
        try withFolder { folder in
            let previous = ClipboardManager.shared
            defer { ClipboardManager.shared = previous }
            SettingsModel.shared.maxHistorySize = 200
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            manager.history = (0 ..< 150).map { ClipboardItem(content: .text("Sample \($0)")) }
            ClipboardManager.shared = manager
            SettingsModel.shared.maxHistorySize = 500
            #expect(manager.history.count == 150)
            SettingsModel.shared.maxHistorySize = 100
            #expect(manager.history.count == 100)
            #expect(texts(manager.history).last == "Sample 99")
            manager.addItemFromService(ClipboardItem(content: .text("New")))
            #expect(manager.history.count == 100)
        }
    }

    // MARK: - H1

    @Test("H1: an unreadable history file is copied aside and never written over, and opens again later")
    func unreadableHistoryIsNeverOverwritten() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("history.json")
            let good = try JSONEncoder().encode([SavedClipboardItem(id: UUID(), text: "Old clip", timestamp: Date())])
            let damaged = Data("[{\"id\":\"not-an-id\",\"text\":\"Old clip\"}]".utf8)
            try damaged.write(to: file)

            let manager = manager(in: folder)
            manager.licenseService = try pro()
            manager.addItemFromService(ClipboardItem(content: .text("New clip")))
            manager.saveHistory()
            #expect(try Data(contentsOf: file) == damaged)
            let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("history-unreadable-") }
            #expect(copies.count == 1)
            let copy = try #require(copies.first)
            #expect(try Data(contentsOf: folder.appendingPathComponent(copy)) == damaged)
            #expect(manager.unreadableHistory?.copy?.lastPathComponent == copy)
            #expect(throws: ClipboardManager.ImportError.self) {
                try manager.writeHistoryBackup(to: folder.appendingPathComponent("backup.json"))
            }

            // A second launch with the same file makes no second copy.
            _ = self.manager(in: folder)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("history-unreadable-") }.count == 1)

            // The file can be read again: old and new clips are both there, and saving works.
            try good.write(to: file)
            #expect(manager.retryLoadingHistory())
            #expect(texts(manager.history) == ["New clip", "Old clip"])
            #expect(texts(self.manager(in: folder).history) == ["New clip", "Old clip"])
        }
    }

    @Test("H1: starting a new history needs a kept copy")
    func startingNewHistoryKeepsTheCopy() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("history.json")
            try Data("damaged".utf8).write(to: file)
            let manager = manager(in: folder)
            manager.addItemFromService(ClipboardItem(content: .text("New clip")))
            let copy = try #require(manager.unreadableHistory?.copy)
            #expect(manager.startNewHistory())
            #expect(try Data(contentsOf: copy) == Data("damaged".utf8))
            #expect(texts(self.manager(in: folder).history) == ["New clip"])
        }
    }

    @Test("H1: a missing encryption key is not replaced by a new one while reading")
    func readingNeverMakesANewKey() throws {
        let account = KeychainHelper.historyEncryptionKeyAccount
        let saved = KeychainHelper.load(account: account)
        defer {
            KeychainHelper.delete(account: account)
            if let saved { KeychainHelper.save(data: saved, account: account) }
        }
        KeychainHelper.delete(account: account)
        let sealed = try HistoryEncryption.encrypt(Data("clip".utf8))
        KeychainHelper.delete(account: account)
        #expect(throws: (any Error).self) { try HistoryEncryption.decrypt(sealed) }
        #expect(!KeychainHelper.exists(account: account))
    }

    @Test("H1: an unreadable snippet file is copied aside and never written over")
    func unreadableSnippetsAreNeverOverwritten() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("snippets.json")
            let damaged = Data("{\"half\":".utf8)
            try damaged.write(to: file)
            let snippets = SnippetManager(isolated: false, storageDirectory: folder)
            snippets.add(Snippet(name: "New", template: "Text"))
            #expect(try Data(contentsOf: file) == damaged)
            let copy = try #require(snippets.unreadableSnippets?.copy)
            #expect(try Data(contentsOf: copy) == damaged)

            try JSONEncoder().encode([Snippet(name: "Old", template: "Text")]).write(to: file)
            #expect(snippets.retryLoadingSnippets())
            #expect(snippets.snippets.map(\.name) == ["Old", "New"])
            #expect(SnippetManager(isolated: false, storageDirectory: folder).snippets.map(\.name) == ["Old", "New"])
        }
    }

    @Test("H1: a picture that cannot be opened now keeps its place and its file")
    func unopenedPictureKeepsItsPlace() throws {
        try withFolder { folder in
            let id = UUID()
            let images = folder.appendingPathComponent("images", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            let sealed = Data("SANECLIP-ENC1\nsealed with a key that is not here".utf8)
            try sealed.write(to: images.appendingPathComponent("\(id.uuidString).png"))
            let item = SavedClipboardItem(
                id: id, text: "[Image]", timestamp: Date(), title: "Receipt", imageDataFilename: "\(id.uuidString).png"
            )
            try JSONEncoder().encode([item]).write(to: folder.appendingPathComponent("history.json"))
            let thumbs = folder.appendingPathComponent("thumbnails", isDirectory: true)
            try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
            let thumb = thumbs.appendingPathComponent("\(id).jpg")
            try sealed.write(to: thumb)
            SettingsModel.shared.maxHistorySize = 0
            let manager = manager(in: folder)
            manager.licenseService = try expiredTrial()
            let older = (0 ..< 49).map { ClipboardItem(content: .text("Older \($0)")) }
            manager.history = older + manager.history
            #expect(manager.history.last?.id == id)
            #expect(manager.history.count == 50)
            let copy = ClipboardItem(content: .text("New clip"))
            manager.addItemFromService(copy)
            #expect(manager.history.count == 50)
            #expect(manager.history.first?.id == copy.id)
            #expect(!manager.history.contains { $0.id == older[48].id })
            #expect((try? Data(contentsOf: thumb)) == sealed)
            #expect(manager.history.contains { $0.id == id && $0.title == "Receipt" })
            #expect(self.manager(in: folder).history.contains { $0.id == id })
            #expect(try Data(contentsOf: images.appendingPathComponent("\(id.uuidString).png")) == sealed)
        }
    }

    @Test("A picture of no size does not close the app when the history is saved")
    func pictureOfNoSizeDoesNotStopSaving() throws {
        try withFolder { folder in
            let manager = manager(in: folder, load: false)
            manager.history = [ClipboardItem(content: .image(NSImage())), ClipboardItem(content: .text("Kept"))]
            manager.saveHistory()
            let saved = self.manager(in: folder).history
            #expect(saved.count == 1)
            #expect(saved.contains { if case .text("Kept") = $0.content { true } else { false } })
        }
    }

    // MARK: - H2

    @Test("H2: an old pin past the limit does not save the history on every check")
    func pinPastTheLimitDoesNotSaveForever() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 50
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            let pinned = ClipboardItem(content: .text("Pinned"))
            manager.history = (0 ..< 45).map { ClipboardItem(content: .text("Sample \($0)")) } + (0 ..< 5).map { _ in
                ClipboardItem(content: .image(NSImage(size: NSSize(width: 64, height: 64))))
            } + [pinned]
            for index in 45 ..< 50 {
                let picture = try #require(NSImage(data: png(width: 300 + index, height: 200)))
                manager.history[index] = ClipboardItem(content: .image(picture))
            }
            manager.pinnedItems = [pinned]
            manager.saveHistory()
            manager.checkClipboardForTesting()
            let before = manager.historySaveCount
            let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            // One minute of checks at four a second.
            for _ in 0 ..< 240 { manager.checkClipboardForTesting() }
            let cpu = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1_000_000
            let saves = manager.historySaveCount - before
            print("H2-MEASURE saves=\(saves) cpu_ms=\(String(format: "%.1f", cpu)) for 240 checks")
            #expect(saves == 0)
            #expect(manager.history.count == 51)
        }
    }

    // MARK: - H3

    #if ENABLE_SYNC
        @Test("A failed build keeps both upload queues and the first seed. Launch prompts cannot stop setup.")
        func directReleaseRegressions() throws {
            let id = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            var queue: [CKSyncEngine.PendingRecordZoneChange] = [.saveRecord(id)]
            var waiting: Set<CKRecord.ID> = [id]
            var seeding = true
            let batch = SyncCoordinator.prepareUploads(
                queue, waiting: &waiting, seeding: &seeding, historyReadable: true,
                build: { _ in throw CocoaError(.fileReadNoPermission) },
                remove: { changes in queue.removeAll { changes.contains($0) } }
            )
            #expect(batch.0.isEmpty && batch.2.isEmpty)
            #expect(queue == [.saveRecord(id)])
            #expect(waiting == [id])
            #expect(seeding)

            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            func source(_ path: String) throws -> String {
                try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            }
            let launch = try source("SaneClipApp.swift")
            #expect(!launch.contains("SaneAppMover.moveToApplicationsFolderIfNeeded"))
            let install = try source("DirectDistributionSupport.swift")
            #expect(install.contains("Show in Finder"))
            #expect(!install.contains("SaneApplicationMover.moveToApplicationsFolderIfNeeded"))
            let sync = try source("Core/Sync/SyncCoordinator.swift")
            #expect(sync.contains("guard historyReadable"))
            #expect(sync.contains("guard Self.historyReadable"))
            #expect(HistoryFooterView.itemCountText(1) == "1 item")
            #expect(HistoryFooterView.itemCountText(2) == "2 items")
            #expect(HistoryFooterView.itemCountText(0) == "0 items")
        }

        @Test("A picture too big for an iCloud record is sent as a smaller copy that opens")
        func bigPictureFitsInRecord() throws {
            // Random pixels do not compress, so this is a worst case.
            let side = 1600
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32
            ))
            arc4random_buf(try #require(bitmap.bitmapData), side * side * 4)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            #expect(png.count > SyncDataModel.maxContentBytes)

            let item = SharedClipboardItem(content: .imageData(png, width: side, height: side))
            let start = Date()
            let record = try SyncDataModel.encode(item, encrypt: false)
            print("bigPictureFitsInRecord: \(png.count) bytes, first encode \(Date().timeIntervalSince(start)) s")
            #expect(try #require(record["content"] as? Data).count <= SyncDataModel.maxContentBytes)

            guard case let .imageData(sent, width, height) = try SyncDataModel.decode(record).content else {
                Issue.record("Expected a picture")
                return
            }
            let opened = try #require(NSBitmapImageRep(data: sent))
            #expect(opened.pixelsWide == width && opened.pixelsHigh == height)

            // A picture that already fits is sent byte for byte.
            let small = SharedClipboardItem(content: .imageData(Data(repeating: 7, count: 1000), width: 1, height: 1))
            guard case let .imageData(same, _, _) = try SyncDataModel.decode(
                SyncDataModel.encode(small, encrypt: false)
            ).content else {
                Issue.record("Expected a picture")
                return
            }
            #expect(same == Data(repeating: 7, count: 1000))
        }

        @Test("Unreadable history pauses saves and deletes without retiring the first upload")
        func unreadableUploadWaits() {
            let id = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let deleted = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let queue: [CKSyncEngine.PendingRecordZoneChange] = [.saveRecord(id), .deleteRecord(deleted)]
            var waiting: Set<CKRecord.ID> = [id]
            var seeding = true
            let batch = SyncCoordinator.prepareUploads(
                queue, waiting: &waiting, seeding: &seeding, historyReadable: false,
                build: { _ in Issue.record("Tried to read unavailable history"); return nil },
                remove: { _ in Issue.record("Removed pending changes") }
            )
            #expect(batch.0.isEmpty && batch.1.isEmpty && batch.2.isEmpty)
            #expect(waiting == [id])
            #expect(seeding)
        }

        @Test("A missing upload leaves both queues without dropping valid saves or deletes")
        func missingUploadLeavesBothQueues() {
            let missing = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let valid = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let deleted = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            var queue: [CKSyncEngine.PendingRecordZoneChange] = [
                .saveRecord(missing), .saveRecord(valid), .deleteRecord(deleted)
            ]
            var waiting = SyncCoordinator.pendingSaveRecordIDs(from: queue)
            var seeding = true
            let batch = SyncCoordinator.prepareUploads(
                queue, waiting: &waiting, seeding: &seeding, historyReadable: true,
                build: { $0 == valid ? CKRecord(recordType: "Clip", recordID: $0) : nil },
                remove: { changes in queue.removeAll { changes.contains($0) } }
            )
            #expect(queue == [.saveRecord(valid), .deleteRecord(deleted)])
            #expect(waiting == [valid])
            #expect(batch.0 == queue)
            #expect(batch.1[valid] != nil)
            #expect(seeding)

            waiting = [missing]
            queue = [.saveRecord(missing)]
            let empty = SyncCoordinator.prepareUploads(
                queue, waiting: &waiting, seeding: &seeding, historyReadable: true, build: { _ in nil },
                remove: { changes in queue.removeAll { changes.contains($0) } }
            )
            #expect(queue.isEmpty)
            #expect(waiting.isEmpty)
            #expect(empty.0.isEmpty)
            #expect(!seeding)
        }

        @Test("Large pictures are built one batch at a time, and every clip is sent in the end")
        func largeUploadsAreBuiltInBatches() {
            var queue = (0 ..< 5).map { _ in
                CKSyncEngine.PendingRecordZoneChange.saveRecord(
                    CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
                )
            }
            let all = SyncCoordinator.pendingSaveRecordIDs(from: queue)
            var waiting = all
            var seeding = true
            var sent: Set<CKRecord.ID> = []
            var batches = 0
            while !queue.isEmpty, batches < 10 {
                var built = 0
                let batch = SyncCoordinator.prepareUploads(
                    queue, waiting: &waiting, seeding: &seeding, historyReadable: true,
                    build: { id in
                        built += 1
                        let record = CKRecord(recordType: "Clip", recordID: id)
                        record["content"] = Data(count: 600_000) as NSData
                        return record
                    },
                    remove: { _ in Issue.record("Removed a waiting clip") }
                )
                #expect(built <= 2)
                #expect(batch.0.count == built && batch.1.count == built)
                sent.formUnion(batch.1.keys)
                queue.removeAll { batch.0.contains($0) }
                batches += 1
            }
            #expect(batches == 3)
            #expect(sent == all)
            #expect(waiting == all && seeding)

            // Without a key every clip would fail the same way, so only one is tried.
            queue = all.map { .saveRecord($0) }
            var tried = 0
            let locked = SyncCoordinator.prepareUploads(
                queue, waiting: &waiting, seeding: &seeding, historyReadable: true,
                build: { _ in tried += 1; throw CocoaError(.fileReadNoPermission) },
                remove: { _ in Issue.record("Removed a waiting clip") }
            )
            #expect(tried == 1 && locked.0.isEmpty && locked.2.isEmpty && waiting == all)
        }

        @Test("H3: turning on sync never pushes out this Mac's clips before they are uploaded")
        func firstSyncKeepsLocalClips() throws {
            try withFolder { folder in
                SettingsModel.shared.maxHistorySize = 50
                let manager = manager(in: folder, load: false)
                manager.licenseService = try pro()
                let now = Date()
                manager.history = (0 ..< 50).map {
                    ClipboardItem(content: .text("Local \($0)"), timestamp: now.addingTimeInterval(Double(-$0) * 60))
                }
                let local = Set(manager.history.map(\.id))
                manager.isFirstSyncUploadPending = { true }
                for index in 0 ..< 60 {
                    manager.insertSyncedItem(ClipboardItem(
                        content: .text("Remote \(index)"), timestamp: now.addingTimeInterval(Double(-index) * 60 - 30)
                    ))
                }
                #expect(local.isSubset(of: Set(manager.history.map(\.id))))
                // Sorted by date, not stacked on top.
                #expect(texts(Array(manager.history.prefix(3))) == ["Local 0", "Remote 0", "Local 1"])
                // Copying during the upload pushes out one clip at most, never a waiting one.
                manager.pendingSyncUploadIDs = { local }
                manager.addItemFromService(ClipboardItem(content: .text("Copied now")))
                #expect(local.isSubset(of: Set(manager.history.map(\.id))))

                // After the upload the limit works as before.
                manager.isFirstSyncUploadPending = { false }
                manager.pendingSyncUploadIDs = { [] }
                manager.addItemFromService(ClipboardItem(content: .text("Copied later")))
                #expect(manager.history.count == 50)
            }
        }

        @Test("H3: a failed upload that will not be sent again stops holding the limit open")
        func finalUploadFailuresAreNotWaitedFor() {
            #expect(SyncCoordinator.isRetriedBySyncEngine(.networkUnavailable))
            #expect(!SyncCoordinator.isRetriedBySyncEngine(.limitExceeded))
            #expect(!SyncCoordinator.isRetriedBySyncEngine(.invalidArguments))
        }

        @Test("A clip refused because iCloud is full is held and sent later, not forgotten")
        func refusedUploadsAreHeld() {
            for code in [CKError.Code.quotaExceeded, .zoneNotFound, .batchRequestFailed, .operationCancelled] {
                #expect(!SyncCoordinator.isRetriedBySyncEngine(code))
                #expect(SyncCoordinator.isSentAgainLater(code))
            }
            #expect(!SyncCoordinator.isSentAgainLater(.invalidArguments))
            #expect(!SyncCoordinator.isSentAgainLater(.networkFailure))

            let held = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let other = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let queue: [CKSyncEngine.PendingRecordZoneChange] = [
                .saveRecord(held), .saveRecord(other), .deleteRecord(held)
            ]
            #expect(SyncCoordinator.changesToSend(queue, held: [held]) == [.saveRecord(other), .deleteRecord(held)])
            #expect(SyncCoordinator.changesToSend(queue, held: []) == queue)
        }

        @Test("Sync shows an error while a clip is stuck, and stops once that clip is sent or deleted")
        func stuckUploadsShowAnError() {
            let picture = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let other = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            func stuck(_ queue: [CKSyncEngine.PendingRecordZoneChange], blocked: Bool, held: Set<CKRecord.ID> = []) -> Bool {
                SyncCoordinator.hasStuckUploads(queue: queue, isBlocked: blocked, held: held)
            }
            // A picture that cannot be opened is the only clip waiting.
            #expect(stuck([.saveRecord(picture)], blocked: true))
            // iCloud is full.
            #expect(stuck([.saveRecord(other), .saveRecord(picture)], blocked: false, held: [picture]))
            // New clips that have not been tried yet are not stuck.
            #expect(!stuck([.saveRecord(other)], blocked: false, held: [picture]))
            // The stuck clip was deleted, or everything was sent.
            #expect(!stuck([.deleteRecord(picture)], blocked: true, held: [picture]))
            #expect(!stuck([], blocked: true, held: [picture]))
        }

        @Test("After a conflict this device wins, every upload is built on iCloud's own copy")
        func conflictWinnerBuildsOnServerCopy() throws {
            let id = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            func record(_ name: String, _ seconds: TimeInterval) -> CKRecord {
                let record = CKRecord(recordType: "Clip", recordID: id)
                record["sourceAppName"] = name
                record["timestamp"] = Date(timeIntervalSince1970: seconds)
                return record
            }
            let server = record("Server", 1)
            server["onlyOnServer"] = "kept"
            let merged = try #require(SyncConflictResolver.resolve(clientRecord: record("Mac", 2), serverRecord: server))
            let rebuilt = record("Mac again", 3)
            // An upload can be cancelled and built again, so the second one must match the first.
            for _ in 1 ... 2 {
                let upload = SyncConflictResolver.recordToUpload(rebuilt, serverCopy: merged)
                #expect(upload["onlyOnServer"] as? String == "kept", "It is a new record, which iCloud refuses again")
                #expect(upload["sourceAppName"] as? String == "Mac again")
            }
            #expect(SyncConflictResolver.recordToUpload(rebuilt, serverCopy: nil) === rebuilt)
        }

        @Test("A clip another device saved first is a settled conflict, not a sync error")
        func conflictsAreNotSyncErrors() {
            let server = CKRecord(recordType: "Clip", recordID: CKRecord.ID(recordName: "synthetic", zoneID: SyncDataModel.zoneID))
            func failure(_ code: CKError.Code, _ info: [String: Any] = [:]) -> CKError {
                CKError(_nsError: NSError(domain: CKErrorDomain, code: code.rawValue, userInfo: info))
            }
            #expect(SyncCoordinator.isConflict(failure(.serverRecordChanged, [CKRecordChangedErrorServerRecordKey: server])))
            #expect(!SyncCoordinator.isConflict(failure(.serverRecordChanged)))
            #expect(!SyncCoordinator.isConflict(failure(.quotaExceeded)))
        }

        @Test("A failed upload does not cancel the deletion of the same clip")
        func deletionOutlivesFailedUpload() {
            let deleted = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let kept = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let queue: [CKSyncEngine.PendingRecordZoneChange] = [.deleteRecord(deleted), .saveRecord(kept)]
            #expect(SyncCoordinator.isDeletedHere(deleted, queue: queue))
            #expect(!SyncCoordinator.isDeletedHere(kept, queue: queue))
        }

        @Test("A picture that cannot be opened stays queued without stopping the other clips")
        func unavailablePictureStaysQueued() {
            let picture = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            let text = CKRecord.ID(recordName: UUID().uuidString, zoneID: SyncDataModel.zoneID)
            var waiting: Set<CKRecord.ID> = [picture, text]
            var seeding = true
            var unavailable: Set<CKRecord.ID> = []
            func prepare(_ queue: [CKSyncEngine.PendingRecordZoneChange]) -> [CKSyncEngine.PendingRecordZoneChange] {
                SyncCoordinator.prepareUploads(
                    queue, waiting: &waiting, seeding: &seeding, historyReadable: true,
                    build: { id in
                        guard id == text else { throw SyncDataModel.SyncError.pictureUnavailable }
                        return CKRecord(recordType: "Clip", recordID: id)
                    },
                    remove: { _ in Issue.record("Removed a picture that is still on this Mac") },
                    unavailable: { unavailable.formUnion($0) }
                ).0
            }

            #expect(prepare([.saveRecord(picture), .saveRecord(text)]) == [.saveRecord(text)])
            #expect(waiting == [text])
            #expect(seeding)
            // The text was sent. Sync must still say that the picture is waiting.
            #expect(SyncCoordinator.hasStuckUploads(queue: [.saveRecord(picture)], isBlocked: false, held: unavailable))

            waiting = []
            #expect(prepare([.saveRecord(picture)]).isEmpty)
            #expect(!seeding)
        }

        @Test("A deletion from another device survives a relaunch until it is applied")
        func remoteDeletionsSurviveRelaunch() throws {
            let suite = "tests.saneclip.deletions.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let deleted = SharedClipboardItem(content: .text("Deleted on the Mac"))
            let kept = SharedClipboardItem(content: .text("Kept"))
            PendingRemoteDeletions.add(deleted.id, defaults: defaults)

            let afterRelaunch = PendingRemoteDeletions.ids(defaults: try #require(UserDefaults(suiteName: suite)))
            let merged = SyncCoordinator.mergingRemoteItems(
                history: [deleted, kept], pinned: [deleted], incoming: [], deletedIDs: afterRelaunch
            )
            #expect(merged.history.map(\.id) == [kept.id])
            #expect(merged.pinned.isEmpty)

            let later = UUID()
            PendingRemoteDeletions.add(later, defaults: defaults)
            PendingRemoteDeletions.remove(afterRelaunch, defaults: defaults)
            #expect(PendingRemoteDeletions.ids(defaults: defaults) == [later])
        }

        @Test("A queued iPhone clip can be rebuilt from its saved history")
        func pendingIPhoneUploadsRebuildFromHistory() {
            let waiting = SharedClipboardItem(content: .text("Still on the phone"))
            let uploaded = SharedClipboardItem(content: .text("Already sent"))

            let restored = SyncCoordinator.restoredPendingItems(
                pendingRecordNames: [waiting.id.uuidString],
                local: [waiting, uploaded]
            )

            #expect(restored.count == 1)
            #expect(restored[waiting.id]?.fullText == "Still on the phone")

            // A pinned clip older than the 50 saved recent ones is stored among the pins only.
            let container = IOSHistoryDataContainer(
                recentItems: [uploaded.storedItem], pinnedItems: [waiting.storedItem, uploaded.storedItem], lastUpdated: Date()
            )
            #expect(SyncCoordinator.savedItems(in: container).map(\.id) == [uploaded.id, waiting.id])
        }
    #endif

    // MARK: - H4

    private func pasteboardItem(html: String, plain: String? = nil) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setData(Data(html.utf8), forType: .html)
        if let plain { item.setString(plain, forType: .string) }
        return item
    }

    @Test("H4: a copied table keeps its blank cells and the words around it")
    func tablesKeepBlankCellsAndSurroundings() {
        let row = "<table><tr><td>A</td><td></td><td>C</td></tr><tr><td></td><td>2</td><td><br></td></tr></table>"
        #expect(ClipboardManager.preferredTextForCapture(
            from: [pasteboardItem(html: row, plain: "A\t\tC\n\t2\t")], sourceAppBundleID: "com.google.Chrome"
        ) == "A\t\tC\n\t2\t")
        #expect(ClipboardManager.preferredTextForCapture(
            from: [pasteboardItem(html: "<p>Before</p>\(row)<p>After</p>", plain: "Before\n\nA\t\tC\n\t2\t\nAfter")],
            sourceAppBundleID: "com.google.Chrome"
        ) == "Before\n\nA\t\tC\n\t2\t\nAfter")
        // Only web markup on the clipboard.
        #expect(ClipboardManager.preferredTextForCapture(
            from: [pasteboardItem(html: "<p>Before</p>\(row)<p>After</p>")], sourceAppBundleID: nil
        ) == "Before\nA\t\tC\n\t2\t\nAfter")
    }

    // MARK: - H6

    @Test("H6: turning on encryption encrypts the pictures already saved")
    func encryptionCoversOldPictures() throws {
        try withFolder { folder in
            let key = KeychainHelper.historyEncryptionKeyAccount
            let savedKey = KeychainHelper.load(account: key)
            defer {
                KeychainHelper.delete(account: key)
                if let savedKey { KeychainHelper.save(data: savedKey, account: key) }
            }
            SettingsModel.shared.encryptHistory = false
            let manager = manager(in: folder, load: false)
            let picture = try #require(NSImage(data: png(width: 400, height: 300, marked: true)))
            let item = ClipboardItem(content: .image(picture))
            manager.history = [item]
            manager.saveHistory()
            let files = manager.storedPictureFiles()
            #expect(files.count == 2)
            let marker = Data("SANECLIP-ENC1\n".utf8)
            #expect(try files.allSatisfy { try !Data(contentsOf: $0).starts(with: marker) })

            SettingsModel.shared.encryptHistory = true
            manager.saveHistory()
            for file in manager.storedPictureFiles() { #expect(manager.encryptStoredPicture(at: file)) }
            #expect(try files.allSatisfy { try Data(contentsOf: $0).starts(with: marker) })
            let full = try #require(manager.fullResolutionImage(for: item))
            #expect(full.size.width == 400)
            #expect(self.manager(in: folder).history.count == 1)
        }
    }

    // MARK: - H7

    @Test("H7: copying the same text again keeps its title, tags, collection, note and pin")
    func copyingAgainKeepsDetails() throws {
        try withFolder { folder in
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            let old = ClipboardItem(
                content: .text("Reply"), timestamp: Date().addingTimeInterval(-600), pasteCount: 4,
                title: "Standard reply", tags: ["work"], collection: "Support", note: "Use for late orders"
            )
            manager.history = [ClipboardItem(content: .text("Other")), old]
            manager.pinnedItems = [old]
            manager.pasteStack = [old]
            manager.addItemFromService(ClipboardItem(content: .text("Reply"), sourceAppName: "Mail"))

            let top = try #require(manager.history.first)
            #expect(texts(manager.history) == ["Reply", "Other"])
            #expect(top.title == "Standard reply")
            #expect(top.tags == ["work"])
            #expect(top.collection == "Support")
            #expect(top.note == "Use for late orders")
            #expect(top.pasteCount == 4)
            #expect(top.sourceAppName == "Mail")
            #expect(manager.pinnedItems.map(\.id) == [top.id])
            #expect(manager.pasteStack.map(\.id) == [top.id])
            #expect(self.manager(in: folder).history.first?.note == "Use for late orders")
        }
    }

    @Test("A settings import asks once for all reduced protections and never for additions alone")
    func confirmPrivacyChanges() async throws {
        try #require(ClipPreferences.isTestHost)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = SettingsModel.shared
        let original = (settings.requireTouchID, settings.protectPasswords, settings.excludedApps, settings.encryptHistory)
        let previous = ClipboardManager.shared
        defer {
            (settings.requireTouchID, settings.protectPasswords, settings.excludedApps, settings.encryptHistory) = original
            ClipboardManager.shared = previous
        }
        let store = manager(in: folder, load: false)
        ClipboardManager.shared = store
        store.history = [ClipboardItem(content: .text("Synthetic"))]
        settings.requireTouchID = true
        settings.protectPasswords = true
        settings.encryptHistory = true
        settings.excludedApps = ["private"]
        try #require(store.saveHistory())
        var requests = 0
        let addition = Data(#"{"excludedApps":["private","another"]}"#.utf8)
        try await settings.importSettings(from: addition) { requests += 1; return false }
        #expect(requests == 0)
        #expect(settings.excludedApps == ["private", "another"])
        for key in ["requireTouchID", "protectPasswords", "encryptHistory", "excludedApps"] {
            let data = try JSONSerialization.data(withJSONObject: [key: key == "excludedApps" ? [] as Any : false as Any])
            requests = 0
            do {
                try await settings.importSettings(from: data) { requests += 1; return false }
                Issue.record("Refusal ignored for \(key)")
            } catch SettingsModel.SettingsError.authenticationRequired {}
            #expect(requests == 1)
            #expect(settings.requireTouchID && settings.encryptHistory && settings.protectPasswords)
            #expect(settings.excludedApps == ["private", "another"])
        }
        requests = 0
        let all = Data(#"{"protectPasswords":false,"requireTouchID":false,"encryptHistory":false,"excludedApps":[]}"#.utf8)
        try await settings.importSettings(from: all) { requests += 1; return true }
        #expect(requests == 1)
        #expect(!settings.requireTouchID && !settings.encryptHistory && !settings.protectPasswords)
        #expect(settings.excludedApps.isEmpty)
        let file = folder.appendingPathComponent("history.json")
        #expect(try !HistoryEncryption.isEncrypted(Data(contentsOf: file)))
    }

    private final class HistoryAuthFixture: SaneClipAppDelegate {
        var allow = false
        var attempts = 0
        override func authenticateWithBiometrics(completion: @escaping @Sendable (Bool) -> Void) {
            attempts += 1
            completion(allow)
        }
    }

    @Test("Settings export and snippet access respect denial, grace and lock off")
    func historyAuthForSettings() async throws {
        try #require(ClipPreferences.isTestHost)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("backup.json")
        let store = manager(in: folder, load: false)
        store.history = [ClipboardItem(content: .text("fixture"))]
        let delegate = HistoryAuthFixture()
        let settings = SettingsModel.shared
        let locked = settings.requireTouchID
        defer { settings.requireTouchID = locked }
        settings.requireTouchID = true
        var revealed = false
        delegate.withHistoryAuth { _ = try? store.writeHistoryBackup(to: file) }
        delegate.withHistoryAuth { revealed = true }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!revealed && delegate.attempts == 2)
        delegate.allow = true
        await withCheckedContinuation { done in
            delegate.withHistoryAuth {
                _ = try? store.writeHistoryBackup(to: file)
                done.resume()
            }
        }
        #expect(try ClipboardManager.summaryOfBackup(at: file).clips == 1)
        delegate.withHistoryAuth { revealed = true }
        #expect(revealed && delegate.attempts == 3)
        settings.requireTouchID = false
        delegate.lastAuthenticationTime = nil
        delegate.allow = false
        revealed = false
        delegate.withHistoryAuth { revealed = true }
        #expect(revealed && delegate.attempts == 3)
    }

    @Test("Preview the actual import warning and the locked snippets screen with no customer data")
    func privacyScreenPreviews() throws {
        try #require(ClipPreferences.isTestHost)
        func attach(_ view: NSView, named name: String) throws {
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            Attachment.record(png, named: name)
        }
        let alert = HistorySettingsView.importResultAlert(count: 2, merge: false, damaged: 1, newLimit: nil)
        #expect(alert.alertStyle == .warning)
        #expect(alert.informativeText.contains("One picture"))
        func preview(_ alert: NSAlert, named name: String) throws {
            alert.layout()
            let window = alert.window
            window.center()
            window.orderFront(nil)
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            if window.windowNumber > 0,
               let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber),
                                                   [.boundsIgnoreFraming, .bestResolution]) {
                let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                Attachment.record(png, named: name)
            } else {
                try attach(#require(window.contentView), named: name)
            }
            window.orderOut(nil)
        }
        try preview(alert, named: "picture-warning.png")
        #if !APP_STORE && !SETAPP
            var guidance: NSAlert?
            SaneAppMover.showGuidance(destinationFree: true, translocated: true, present: {
                guidance = $0
                return .alertSecondButtonReturn
            }, reveal: { Issue.record("Preview must not open Finder") })
            try preview(#require(guidance), named: "translocated-guidance.png")
        #endif
        let settings = SettingsModel.shared
        let previous = settings.requireTouchID
        defer { settings.requireTouchID = previous }
        settings.requireTouchID = true
        let content = SnippetsSettingsView(licenseService: nil)
            .frame(width: 560, height: 440).background(Color(nsColor: .windowBackgroundColor))
            .preferredColorScheme(.dark)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 440)
        try attach(host, named: "snippets-locked.png")
    }

    @Test("Switching apps keeps an open snippet editor mounted until its draft is saved or cancelled")
    func snippetDraftSurvivesSwitch() {
        var access = SnippetAccess.locked
        access.leave(editing: false) // The authentication prompt takes focus before it completes.
        #expect(!access.showsContent(requiresLock: true))
        #expect(access.showsContent(requiresLock: false))
        access = .unlocked
        access.leave(editing: true)
        #expect(access == .lockAfterEditing)
        #expect(access.showsContent(requiresLock: true))
        access.editorClosed()
        #expect(!access.showsContent(requiresLock: true))
        access = .unlocked
        access.editorClosed()
        #expect(access.showsContent(requiresLock: true))
        access.leave(editing: false)
        #expect(!access.showsContent(requiresLock: true))
    }

    @Test("A settings file that would delete older clips needs the owner")
    func settingsImportCannotShortenHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = SettingsModel.shared
        let original = (settings.maxHistorySize, settings.autoExpireHours)
        let previous = ClipboardManager.shared
        defer {
            ClipboardManager.shared = previous
            (settings.maxHistorySize, settings.autoExpireHours) = original
        }
        let store = manager(in: folder, load: false)
        ClipboardManager.shared = store
        settings.maxHistorySize = 0
        settings.autoExpireHours = 0
        store.history = (0 ..< 60).map { ClipboardItem(content: .text("Clip \($0)")) }

        for file in [#"{"maxHistorySize":50}"#, #"{"autoExpireHours":1}"#] {
            var requests = 0
            do {
                try await settings.importSettings(from: Data(file.utf8)) { requests += 1; return false }
                Issue.record("Refusal ignored for \(file)")
            } catch SettingsModel.SettingsError.authenticationRequired {}
            #expect(requests == 1)
            #expect(settings.maxHistorySize == 0 && settings.autoExpireHours == 0)
            #expect(store.history.count == 60)
        }

        // Keeping clips longer deletes nothing, so it does not ask.
        settings.maxHistorySize = 100
        settings.autoExpireHours = 24
        let longer = Data(#"{"maxHistorySize":500,"autoExpireHours":0}"#.utf8)
        try await settings.importSettings(from: longer) { Issue.record("Asked without a reason"); return false }
        #expect(settings.maxHistorySize == 500 && settings.autoExpireHours == 0)

        let shorter = Data(#"{"maxHistorySize":50}"#.utf8)
        try await settings.importSettings(from: shorter) { true }
        #expect(settings.maxHistorySize == 50 && store.history.count == 50)
    }

    @Test("A Shortcut asking for a negative number of clips gets none")
    func negativeShortcutLimit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let previous = ClipboardManager.shared
        let locked = SettingsModel.shared.requireTouchID
        defer {
            ClipboardManager.shared = previous
            SettingsModel.shared.requireTouchID = locked
        }
        SettingsModel.shared.requireTouchID = false
        let store = manager(in: folder, load: false)
        ClipboardManager.shared = store
        store.history = [ClipboardItem(content: .text("Synthetic"))]

        let recent = GetClipboardHistoryIntent()
        recent.limit = -1
        recent.pinnedOnly = false
        #expect(try await recent.perform().value == [])
        let search = SearchClipboardIntent()
        search.query = "synthetic"
        search.limit = -1
        #expect(try await search.perform().value == [])

        let clip = WidgetClipboardItem(
            id: UUID(), preview: "Synthetic", timestamp: Date(), isPinned: false, sourceAppName: nil, contentType: .text
        )
        let phone = WidgetDataContainer(recentItems: Array(repeating: clip, count: 30), pinnedItems: [], lastUpdated: Date())
        #expect(phone.recentPreviews(-1).isEmpty)
        #expect(phone.recentPreviews(5).count == 5)
        #expect(phone.recentPreviews(500).count == 20)
        search.limit = 5
        #expect(try await search.perform().value == ["Synthetic"])
    }

    @Test("Settings files cannot silently weaken privacy or partly apply a failed encryption change")
    func settingsImportPrivacy() throws {
        try withFolder { folder in
            let settings = SettingsModel.shared
            let original = (settings.requireTouchID, settings.protectPasswords, settings.excludedApps)
            let previous = ClipboardManager.shared
            defer {
                (settings.requireTouchID, settings.protectPasswords, settings.excludedApps) = original
                ClipboardManager.shared = previous
            }
            let store = manager(in: folder, load: false)
            ClipboardManager.shared = store
            settings.maxHistorySize = 50
            settings.requireTouchID = true
            settings.protectPasswords = true
            settings.encryptHistory = true
            settings.excludedApps = ["test.private"]
            let data = try JSONSerialization.data(withJSONObject: [
                "protectPasswords": false, "requireTouchID": false, "encryptHistory": false,
                "maxHistorySize": 100, "excludedApps": []
            ] as [String: Any])
            #expect(throws: SettingsModel.SettingsError.self) { try settings.importSettings(from: data) }
            #expect(settings.requireTouchID && settings.encryptHistory && settings.protectPasswords)
            #expect(settings.excludedApps == ["test.private"])
            #expect(settings.maxHistorySize == 50)
            settings.encryptHistory = false
            settings.maxHistorySize = 50
            let change = try JSONSerialization.data(withJSONObject: ["encryptHistory": true, "maxHistorySize": 100] as [String: Any])
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            #expect(throws: SettingsModel.SettingsError.self) { try settings.importSettings(from: change) }
            #expect(settings.maxHistorySize == 50)
            #expect(!settings.encryptHistory)
        }
    }

    @Test("Settings export and snippets use the history gate before showing content")
    func settingsPrivacyRoutes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let history = try String(contentsOf: root.appendingPathComponent("UI/Settings/HistorySettingsView.swift"), encoding: .utf8)
        let snippets = try String(contentsOf: root.appendingPathComponent("UI/Settings/SnippetsSettingsView.swift"), encoding: .utf8)
        #expect(history.contains("withHistoryAuth"))
        #expect(snippets.contains("withHistoryAuth"))
    }

    @Test("A picture without writable assets never blocks later clips or encryption")
    func unsavablePictureKeepsText() throws {
        try withFolder { folder in
            try #require(ClipPreferences.isTestHost)
            let previous = ClipboardManager.shared
            defer { ClipboardManager.shared = previous }
            SettingsModel.shared.encryptHistory = false
            for name in ["images", "thumbnails"] {
                try Data("blocked".utf8).write(to: folder.appendingPathComponent(name))
            }
            let store = manager(in: folder, load: false)
            ClipboardManager.shared = store
            let first = ClipboardItem(content: .text("Before"))
            let last = ClipboardItem(content: .text("After"))
            let picture = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 80, height: 60)))))
            store.history = [first, picture, last]
            #expect(store.saveHistory())
            #expect(manager(in: folder).history.map(\.id) == [first.id, last.id])
            let added = ClipboardItem(content: .text("New"))
            store.addItemFromService(added)
            #expect(manager(in: folder).history.map(\.id) == [added.id, first.id, last.id])
            try SettingsModel.shared.changeHistoryEncryption(true)
            let bytes = try Data(contentsOf: folder.appendingPathComponent("history.json"))
            #expect(HistoryEncryption.isEncrypted(bytes))
            #expect(manager(in: folder).history.map(\.id) == [added.id, first.id, last.id])
        }
    }

    @Test("An undecodable backup image falls back to its label and other clips still restore")
    func damagedBackupPicture() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("backup.json")
            let text = SavedClipboardItem(id: UUID(), text: "Keep", timestamp: Date())
            let damaged = SavedClipboardItem(id: UUID(), text: "[Image]", timestamp: Date(), imageData: Data("broken".utf8))
            try JSONEncoder().encode([text, damaged]).write(to: file)
            let store = manager(in: folder, load: false)
            var warnings: [Int] = []
            let count = try store.importHistory(from: file, merge: false) { warnings.append($0) }
            #expect(warnings == [1])
            #expect(count == 2)
            #expect(manager(in: folder).history.map(\.preview) == ["Keep", "[Image]"])
        }
    }

    @Test("An import that cannot be written preserves the previous clips, pins and limit")
    func importWriteFailure() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 50
            SettingsModel.shared.encryptHistory = false
            let file = folder.appendingPathComponent("backup.json")
            let source = manager(in: folder.appendingPathComponent("source"), load: false)
            source.history = (0 ..< 51).map { ClipboardItem(content: .text("Sample \($0)")) }
            _ = try source.writeHistoryBackup(to: file)
            let target = folder.appendingPathComponent("target")
            let store = manager(in: target, load: false)
            let old = ClipboardItem(content: .text("Keep"))
            store.history = [old]
            store.pinnedItems = [old]
            store.saveHistory()
            let disk = target.appendingPathComponent("history.json")
            let before = try Data(contentsOf: disk)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: target.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path) }
            #expect(throws: ClipboardManager.ImportError.self) {
                try store.importHistory(from: file, merge: false, keepPins: false)
            }
            #expect(store.history.map(\.id) == [old.id])
            #expect(store.pinnedItems.map(\.id) == [old.id])
            #expect(SettingsModel.shared.maxHistorySize == 50)
            #expect(try Data(contentsOf: disk) == before)
            #expect(manager(in: target).history.map(\.id) == [old.id])
        }
    }

    @Test("Refusing key access restores the setting and preserves the readable file")
    func encryptionSaveFailure() throws {
        try withFolder { folder in
            let previous = ClipboardManager.shared
            defer { ClipboardManager.shared = previous }
            let settings = SettingsModel.shared
            settings.encryptHistory = false
            let store = manager(in: folder, load: false)
            ClipboardManager.shared = store
            let old = ClipboardItem(content: .text("Saved"))
            store.history = [old]
            try #require(store.saveHistory())
            let disk = folder.appendingPathComponent("history.json")
            let before = try Data(contentsOf: disk)
            #expect(throws: SettingsModel.SettingsError.self) {
                try settings.changeHistoryEncryption(true) { _ in
                    throw HistoryEncryption.EncryptionError.keyAccessRequiresUserApproval
                }
            }
            #expect(!settings.encryptHistory)
            #expect(!ClipPreferences.current.bool(forKey: "encryptHistory"))
            #expect(try Data(contentsOf: disk) == before)
            #expect(manager(in: folder).history.map(\.id) == [old.id])
        }
    }

    @Test("Failed decryption save keeps the lock on and the previous encrypted file readable")
    func failedEncryptionDisable() throws {
        try withFolder { folder in
            try #require(ClipPreferences.isTestHost)
            let previous = ClipboardManager.shared
            defer { ClipboardManager.shared = previous }
            let settings = SettingsModel.shared
            settings.encryptHistory = true
            let store = manager(in: folder, load: false)
            ClipboardManager.shared = store
            let old = ClipboardItem(content: .text("Encrypted fixture"))
            store.history = [old]
            try #require(store.saveHistory())
            let disk = folder.appendingPathComponent("history.json")
            let before = try Data(contentsOf: disk)
            try #require(HistoryEncryption.isEncrypted(before))
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            #expect(throws: SettingsModel.SettingsError.self) {
                try settings.changeHistoryEncryption(false)
            }
            #expect(settings.encryptHistory)
            #expect(ClipPreferences.current.bool(forKey: "encryptHistory"))
            #expect(try Data(contentsOf: disk) == before)
            #expect(manager(in: folder).history.map(\.id) == [old.id])
            store.history.append(ClipboardItem(content: .text("Only in memory")))
            #expect(!store.saveHistory())
            #expect(store.history.count == 2)
            #expect(try Data(contentsOf: disk) == before)
        }
    }

    @Test("Privacy switches empty seeded previews immediately, even if the history cannot be saved")
    func privacyClearsPreviews() throws {
        try withFolder { folder in
            let settings = SettingsModel.shared
            let original = settings.clearWidgetPreviews
            let locked = settings.requireTouchID
            defer {
                settings.requireTouchID = locked
                settings.clearWidgetPreviews = original
            }
            let store = manager(in: folder, load: false)
            var previews = ["test preview"]
            var reloads = 0
            settings.clearWidgetPreviews = {
                store.clearWidgetPreviews(clear: { previews.removeAll() }, reload: { reloads += 1 })
            }
            settings.requireTouchID = false
            settings.requireTouchID = true
            #expect(previews.isEmpty && reloads == 1)
            settings.requireTouchID = false
            previews = ["second preview"]
            settings.encryptHistory = false
            settings.encryptHistory = true
            #expect(previews.isEmpty && reloads == 2)
            #expect(store.historySaveCount == 0)
        }
    }

    @Test("Failed Replace All restores the unreadable state and preserves existing picture files")
    func failedPictureImport() throws {
        try withFolder { folder in
            SettingsModel.shared.encryptHistory = false
            let target = folder.appendingPathComponent("target")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let disk = target.appendingPathComponent("history.json")
            let damaged = Data("invalid".utf8)
            try damaged.write(to: disk)
            let store = manager(in: target)
            let recovery = try #require(store.unreadableHistory?.copy)
            let source = manager(in: folder.appendingPathComponent("source"), load: false)
            let item = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 50, height: 60)))))
            source.history = [item]
            source.saveHistory()
            let file = folder.appendingPathComponent("backup.json")
            _ = try source.writeHistoryBackup(to: file)
            _ = store.storedPictureFiles()
            let existing = target.appendingPathComponent("images/\(item.id.uuidString).png")
            let prior = Data("preexisting".utf8)
            try prior.write(to: existing)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: target.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path) }
            #expect(throws: ClipboardManager.ImportError.self) {
                try store.importHistory(from: file, merge: false, keepPins: false)
            }
            #expect(store.unreadableHistory?.copy == recovery)
            #expect(try Data(contentsOf: disk) == damaged)
            #expect(try Data(contentsOf: existing) == prior)
            #expect(store.storedPictureFiles().count == 1)
            #expect(manager(in: target).unreadableHistory != nil)
        }
    }

    @Test("Expiry and unavailable licensing cannot turn off saved privacy choices")
    func licenseIndependentPrivacy() async throws {
        let previous = ClipboardManager.shared
        let locked = SettingsModel.shared.requireTouchID
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        ClipboardManager.shared = manager
        defer {
            SettingsModel.shared.requireTouchID = locked
            ClipboardManager.shared = previous
        }
        let suite = "tests.privacy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "encryptHistory")
        SettingsModel.shared.requireTouchID = true
        for license in [nil, try expiredTrial(), try pro()] {
            manager.licenseService = license
            #if ENABLE_SYNC
                #expect(SyncCoordinator.shouldEncryptSyncedContent(defaults: defaults))
            #endif
            var requested = false
            do {
                try await IntentSecurityGate.verifyHistoryAccess {
                    requested = true
                    throw CancellationError()
                }
                Issue.record("Shortcut ignored the saved lock")
            } catch is CancellationError {}
            #expect(requested)
            let commands: [URLSchemeCommand] = [.copy(text: "Sample"), .paste(index: 0), .clear, .snippet(name: "Test", values: [:])]
            for command in commands {
                var attempts = 0
                let allowed = URLSchemeHandler.authorize(command) {
                    attempts += 1
                    return false
                }
                #expect(!allowed)
                #expect(attempts == 1)
            }
        }
    }

    @Test("Privacy checks precede history access and invalid URLs stay out of logs")
    func privacyPaths() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let intents = try source("Core/Intents/SaneClipIntents.swift")
        let urls = try source("Core/URLScheme/URLSchemeHandler.swift")
        #expect(intents.components(separatedBy: "try await IntentSecurityGate.verifyHistoryAccess()").count == 7)
        #expect(intents.components(separatedBy: "enum IntentSecurityGate").last?.contains(".isPro") == false)
        #expect(!urls.contains(#"unrecognized URL: \(url)"#))
        #expect(!urls.contains("ClipboardManager.shared?.licenseService?.isPro"))
        #expect(!PasteMode.standard.description.contains("original formatting"))
    }

    // MARK: - H8

    @Test("H8: a backup carries pictures and pins to a new Mac at full size")
    func backupCarriesPictures() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 50
            let here = manager(in: folder.appendingPathComponent("here"), load: false)
            let picture = try #require(NSImage(data: png(width: 640, height: 480, marked: true)))
            let image = ClipboardItem(content: .image(picture), timestamp: Date(), title: "Receipt")
            let older = (0 ..< 59).map {
                ClipboardItem(content: .text("Sample \($0)"), timestamp: Date().addingTimeInterval(Double(-$0) - 1))
            }
            here.history = [image] + older
            here.pinnedItems = [older[3], image]
            here.saveHistory()
            let file = folder.appendingPathComponent("backup.json")
            let summary = try here.writeHistoryBackup(to: file)
            #expect(summary == .init(clips: 60, pictures: 1, pins: 2, picturesWithoutFile: 0))
            #expect(try ClipboardManager.summaryOfBackup(at: file) == summary)

            let there = manager(in: folder.appendingPathComponent("there"), load: false)
            there.licenseService = try pro()
            #expect(try there.importHistory(from: file, merge: false) == 60)
            let restored = try #require(there.history.first { $0.id == image.id })
            guard case .image = restored.content else { Issue.record("the picture came back as text"); return }
            #expect(restored.title == "Receipt")
            #expect(there.fullResolutionImage(for: restored)?.size.width == 640)
            #expect(there.pinnedItems.map(\.id) == [older[3].id, image.id])
            // The default limit of 50 must not cut the backup at the next copy.
            there.addItemFromService(ClipboardItem(content: .text("New")))
            #expect(there.history.count == 61)
            #expect(self.manager(in: folder.appendingPathComponent("there")).history.count == 61)
        }
    }

    @Test("H8: Replace All keeps pins unless the customer says no, and old backups still open")
    func replaceAllKeepsPins() throws {
        try withFolder { folder in
            let picture = try #require(NSImage(data: png(width: 320, height: 200)))
            let image = ClipboardItem(content: .image(picture))
            let pinned = ClipboardItem(content: .text("Pinned"))
            @MainActor func fresh(_ name: String) -> ClipboardManager {
                let manager = manager(in: folder.appendingPathComponent(name), load: false)
                manager.history = [pinned, image]
                manager.pinnedItems = [pinned]
                manager.saveHistory()
                return manager
            }
            // As 2.3.29 wrote it: no picture data, no pins, and one ID twice.
            let repeated = UUID()
            let old = [
                SavedClipboardItem(id: image.id, text: "[Image]", timestamp: Date()),
                SavedClipboardItem(id: repeated, text: "First", timestamp: Date()),
                SavedClipboardItem(id: repeated, text: "Second", timestamp: Date())
            ]
            let file = folder.appendingPathComponent("old.json")
            try JSONEncoder().encode(old).write(to: file)
            #expect(try ClipboardManager.summaryOfBackup(at: file).picturesWithoutFile == 1)

            let keeping = fresh("keeping")
            try keeping.importHistory(from: file, merge: false)
            #expect(keeping.pinnedItems.map(\.id) == [pinned.id])
            #expect(keeping.history.contains { $0.id == pinned.id })
            #expect(keeping.history.filter { $0.id == repeated }.count == 1)
            guard case .image? = keeping.history.first(where: { $0.id == image.id })?.content else {
                Issue.record("a picture this Mac still has was replaced by text")
                return
            }
            let dropping = fresh("dropping")
            try dropping.importHistory(from: file, merge: false, keepPins: false)
            #expect(dropping.pinnedItems.isEmpty)
        }
    }

    // MARK: - Mediums and the crash

    @Test("Pins come back in the customer's order")
    func pinsKeepTheirOrder() {
        let items = (0 ..< 4).map { ClipboardItem(content: .text("\($0)")) }
        let saved = [2, 0, 3].map { items[$0].id.uuidString }
        #expect(ClipboardManager.items(withSavedIDs: saved, in: items).map(\.id) == [items[2].id, items[0].id, items[3].id])
    }

    @Test("Repeated IDs in an imported file do not crash the app")
    func repeatedIDsDoNotCrash() throws {
        let item = ClipboardItem(content: .text("One"))
        #expect(ClipboardManager.items(withSavedIDs: [item.id.uuidString], in: [item, item]).count == 1)
        try withFolder { folder in
            let twice = SavedClipboardItem(id: item.id, text: "One", timestamp: Date())
            try JSONEncoder().encode([twice, twice]).write(to: folder.appendingPathComponent("history.json"))
            #expect(manager(in: folder).history.count == 1)
        }
    }

    @Test("A second fast paste leaves the clipboard and the stack alone")
    func secondFastPasteWaits() throws {
        try withFolder { folder in
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            let items = [ClipboardItem(content: .text("One")), ClipboardItem(content: .text("Two"))]
            manager.history = items
            manager.pasteStack = items
            let count = NSPasteboard.general.changeCount
            manager.setPasteInFlightForTesting(true)
            manager.pasteFromStack()
            #expect(manager.pasteStack.map(\.id) == items.map(\.id))
            #expect(!manager.paste(item: items[0]))
            #expect(!manager.pasteAsPlainText(item: items[0]))
            #expect(NSPasteboard.general.changeCount == count)
        }
    }

    @Test("Cleaning a link keeps its escapes and leaves longer text alone")
    func linkCleaningKeepsText() {
        #expect(ClipboardItem.stripTrackingParams(from: "https://example.com/f?sig=a%2Bb%3D&utm_source=x")
            == "https://example.com/f?sig=a%2Bb%3D")
        #expect(ClipboardItem.stripTrackingParams(from: "https://example.com/f?sig=a%2Bb") == "https://example.com/f?sig=a%2Bb")
        let sentence = "https://example.com/?utm_source=x is the page we talked about\nSee you Friday"
        #expect(ClipboardItem.stripTrackingParams(from: sentence) == sentence)
    }

    @Test("Two same-size pictures with a plain top corner are different clips")
    func picturesWithTheSameCornerDiffer() throws {
        let plain = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 200, height: 120)))))
        let marked = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 200, height: 120, marked: true)))))
        #expect(plain.contentHash != marked.contentHash)
        let again = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 200, height: 120)))))
        #expect(plain.contentHash == again.contentHash)
    }

    @Test("saneclip://search and saneclip://export have something listening, and Clear History asks first")
    func urlCommandsAndClearAreWired() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let safety = try source("UI/SaneClipAppDelegate+DataSafety.swift")
        let app = try source("SaneClipApp.swift")
        #expect(app.contains("observeDataSafetyRequests()"))
        #expect(safety.contains("name: .openSearchWithQuery"))
        #expect(safety.contains("name: .triggerExport"))
        #expect(try source("UI/History/ClipboardHistoryView.swift").contains("publisher(for: .historySearchQueryRequested)"))
        #expect(try source("UI/Settings/HistorySettingsView.swift").contains("publisher(for: .settingsHistoryExportRequested)"))
        let menu = try #require(app.components(separatedBy: "@objc func clearHistoryFromMenu() {").last)
        #expect(menu.hasPrefix("\n        confirmAndClearHistory()"))
        #expect(SaneClipAppDelegate.clearHistoryWarning(count: 12, isSyncing: true)
            == "This deletes 12 clips from this Mac and your synced devices. Pinned clips stay. You cannot undo this.")
    }
}
