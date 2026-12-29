import AppKit
import Foundation
@testable import SaneClip
import SaneUI
import Testing

/// The data-loss faults from the 097a288 review, written only against functions that 2.3.29 also has,
/// so the same file runs on the old code and fails there. Every file is in a folder made for the test.
@Suite("Customer data safety on old and new code", .serialized)
@MainActor
struct DataSafetyRegressionTests {
    private struct EmptyKeychain: KeychainServiceProtocol {
        func bool(forKey _: String) throws -> Bool? { nil }
        func string(forKey _: String) throws -> String? { nil }
        func set(_: Bool, forKey _: String) throws {}
        func set(_: String, forKey _: String) throws {}
        func delete(_: String) throws {}
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-regression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let limit = SettingsModel.shared.maxHistorySize
        defer { SettingsModel.shared.maxHistorySize = limit }
        try body(folder)
    }

    private func manager(in folder: URL, load: Bool = true) -> ClipboardManager {
        ClipboardManager(startMonitoring: false, loadPersistedState: load, persistenceEnabled: true, storageDirectory: folder)
    }

    private func expiredTrial() throws -> LicenseService {
        let suite = "tests.saneclip.regression.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Date().addingTimeInterval(-15 * 86400).timeIntervalSince1970, forKey: "test.trial.started_at")
        let license = try LicenseService(
            appName: "SaneClip",
            checkoutURL: #require(URL(string: "https://saneclip.com")),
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
        let license = try LicenseService(
            appName: "SaneClip", checkoutURL: #require(URL(string: "https://saneapps.com")), proTrial: nil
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

    private func pictureFiles(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path)) ?? [])
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("C1 old/new: a trial that ends with the app open keeps all 75 clips and their pictures")
    func trialEndKeepsClips() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 100
            let manager = manager(in: folder)
            manager.licenseService = try pro()
            let now = Date()
            manager.history = try (0 ..< 75).map { index in
                let date = now.addingTimeInterval(Double(-index))
                guard index >= 70 else { return ClipboardItem(content: .text("Sample \(index)"), timestamp: date) }
                let picture = try #require(NSImage(data: png(width: 40 + index, height: 30)))
                return ClipboardItem(content: .image(picture), timestamp: date)
            }
            manager.saveHistory()
            let ids = Set(manager.history.map(\.id))
            let pictures = pictureFiles(in: folder)
            #expect(pictures.count == 5)

            manager.licenseService = try expiredTrial()
            manager.checkClipboardForTesting()
            #expect(ids.isSubset(of: Set(manager.history.map(\.id))))
            #expect(pictureFiles(in: folder) == pictures)
            #expect(ids.isSubset(of: Set(self.manager(in: folder).history.map(\.id))))
        }
    }

    @Test("H1 old/new: an unreadable history file is kept, not written over by the next copy")
    func unreadableHistoryKept() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("history.json")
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
        }
    }

    @Test("H1 old/new: reading with a missing encryption key does not make a new key")
    func readingMakesNoKey() throws {
        let account = KeychainHelper.historyEncryptionKeyAccount
        let saved = KeychainHelper.load(account: account)
        defer {
            _ = KeychainHelper.delete(account: account)
            if let saved { _ = KeychainHelper.save(data: saved, account: account) }
        }
        _ = KeychainHelper.delete(account: account)
        let sealed = try HistoryEncryption.encrypt(Data("clip".utf8))
        _ = KeychainHelper.delete(account: account)
        #expect(throws: (any Error).self) { try HistoryEncryption.decrypt(sealed) }
        #expect(!KeychainHelper.exists(account: account))
    }

    @Test("H1 old/new: a picture that cannot be opened now keeps its place")
    func unopenedPictureKept() throws {
        try withFolder { folder in
            let id = UUID()
            let images = folder.appendingPathComponent("images", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            let thumbnails = folder.appendingPathComponent("thumbnails", isDirectory: true)
            try FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
            let other = UUID()
            let original = images.appendingPathComponent("\(id).png")
            let thumbnail = thumbnails.appendingPathComponent("\(other).jpg")
            let sealed = Data("SANECLIP-ENC1\nsealed with a key that is not here".utf8)
            try sealed.write(to: original)
            try sealed.write(to: thumbnail)
            let items = [
                SavedClipboardItem(id: id, text: "[Image]", timestamp: Date(), imageDataFilename: original.lastPathComponent),
                SavedClipboardItem(id: other, text: "[Image]", timestamp: Date(), imageThumbnailFilename: thumbnail.lastPathComponent)
            ]
            try JSONEncoder().encode(items).write(to: folder.appendingPathComponent("history.json"))
            let manager = manager(in: folder)
            manager.addItemFromService(ClipboardItem(content: .text("New clip")))
            #expect(!FileManager.default.fileExists(atPath: thumbnails.appendingPathComponent("\(id).jpg").path))
            #expect(!FileManager.default.fileExists(atPath: images.appendingPathComponent("\(other).png").path))
            #expect(try Data(contentsOf: original) == sealed)
            #expect(try Data(contentsOf: thumbnail) == sealed)
            let reopened = self.manager(in: folder)
            #expect(reopened.history.contains { $0.id == id })
            #expect(reopened.history.contains { $0.id == other })
            for pictureID in [id, other] {
                let picture = try #require(reopened.history.first { $0.id == pictureID })
                let payload: SharedClipboardContent? = reopened.sharedContent(for: picture)
                #expect(payload == nil)
            }
            let text = ClipboardItem(content: .text("Still syncs"))
            let payload: SharedClipboardContent? = reopened.sharedContent(for: text)
            #expect(payload != nil)
        }
    }

    @Test("H2 old/new: an old pin past the limit does not make the timer save the history")
    func pinPastLimitDoesNotSave() throws {
        try withFolder { folder in
            SettingsModel.shared.maxHistorySize = 50
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            let pinned = ClipboardItem(content: .text("Pinned"), timestamp: Date().addingTimeInterval(-3600))
            manager.history = (0 ..< 50).map { ClipboardItem(content: .text("Sample \($0)")) } + [pinned]
            manager.pinnedItems = [pinned]
            manager.saveHistory()
            manager.checkClipboardForTesting()
            let file = folder.appendingPathComponent("history.json")
            try FileManager.default.removeItem(at: file)
            for _ in 0 ..< 4 { manager.checkClipboardForTesting() }
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(manager.history.count == 51)
        }
    }

    #if ENABLE_SYNC
        @Test("C1 old/new: a sync delivery after expiry cannot cut 75 saved clips to 50")
        func syncAfterExpiryKeepsExistingHistory() throws {
            try withFolder { folder in
                SettingsModel.shared.maxHistorySize = 50
                let manager = manager(in: folder, load: false)
                manager.licenseService = try expiredTrial()
                manager.history = (0 ..< 75).map { ClipboardItem(content: .text("Local \($0)")) }
                let local = Set(manager.history.map(\.id))
                manager.insertSyncedItem(ClipboardItem(content: .text("Older"), timestamp: .distantPast))
                #expect(local.isSubset(of: Set(manager.history.map(\.id))))
            }
        }

        @Test("H5 old/new: Sync explains the device key limitation")
        func syncWarning() throws {
            let view = try source("Core/Sync/SyncSettingsView.swift")
            #expect(view.contains("Encrypted clips cannot be opened on your other devices yet"))
        }

        @Test("Every build asks for the push permission CKSyncEngine needs to hear about new clips")
        func pushEntitlements() throws {
            let expected = [
                ("SaneClip/SaneClip", "com.apple.developer.aps-environment", "production"),
                ("SaneClip/SaneClipAppStore", "com.apple.developer.aps-environment", "production"),
                ("SaneClip/SaneClipSetapp", "com.apple.developer.aps-environment", "production"),
                ("SaneClip/SaneClipDebug", "com.apple.developer.aps-environment", "development"),
                ("iOS/SaneClipIOS", "aps-environment", "production"),
                ("iOS/SaneClipIOSDebug", "aps-environment", "development")
            ]
            for (file, key, value) in expected {
                let data = try Data(source("\(file).entitlements").utf8)
                let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                #expect(plist?[key] as? String == value, "\(file)")
            }
        }

        @Test("Sync Now follows its own flag, so a stuck status cannot lock the button")
        func syncNowButton() throws {
            let view = try source("Core/Sync/SyncSettingsView.swift")
            #expect(view.contains("Task { await coordinator.syncNow() }"))
            #expect(view.contains(".disabled(coordinator.isSyncingNow)"))
            let coordinator = try source("Core/Sync/SyncCoordinator.swift")
            #expect(coordinator.contains("defer { isSyncingNow = false }"))
        }

        @Test("H3 old/new: older clips arriving from iCloud never push out this Mac's newer clips")
        func syncedOlderClipsDoNotPushOutLocal() throws {
            try withFolder { folder in
                SettingsModel.shared.maxHistorySize = 50
                let manager = manager(in: folder, load: false)
                manager.licenseService = try pro()
                let now = Date()
                manager.history = (0 ..< 50).map {
                    ClipboardItem(content: .text("Local \($0)"), timestamp: now.addingTimeInterval(Double(-$0) * 60))
                }
                let local = Set(manager.history.map(\.id))
                for index in 0 ..< 60 {
                    manager.insertSyncedItem(ClipboardItem(
                        content: .text("Remote \(index)"), timestamp: now.addingTimeInterval(Double(-100 - index) * 60)
                    ))
                }
                #expect(local.isSubset(of: Set(manager.history.map(\.id))))
            }
        }
    #endif

    @Test("H4 old/new: a copied table keeps its blank cells and the words around it")
    func tablesKeepCells() {
        func item(html: String, plain: String) -> NSPasteboardItem {
            let item = NSPasteboardItem()
            item.setData(Data(html.utf8), forType: .html)
            item.setString(plain, forType: .string)
            return item
        }
        let row = "<table><tr><td>A</td><td></td><td>C</td></tr></table>"
        #expect(ClipboardManager.preferredTextForCapture(
            from: [item(html: row, plain: "A\t\tC")], sourceAppBundleID: "com.google.Chrome"
        ) == "A\t\tC")
        #expect(ClipboardManager.preferredTextForCapture(
            from: [item(html: "<p>Before</p>\(row)<p>After</p>", plain: "Before\n\nA\t\tC\nAfter")],
            sourceAppBundleID: "com.google.Chrome"
        ) == "Before\n\nA\t\tC\nAfter")
    }

    @Test("H6 old/new: turning on encryption also encrypts pictures saved before")
    func encryptionCoversOldPictures() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-regression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = KeychainHelper.historyEncryptionKeyAccount
        let savedKey = KeychainHelper.load(account: key)
        let encrypted = SettingsModel.shared.encryptHistory
        defer {
            SettingsModel.shared.encryptHistory = encrypted
            _ = KeychainHelper.delete(account: key)
            if let savedKey { _ = KeychainHelper.save(data: savedKey, account: key) }
            try? FileManager.default.removeItem(at: folder)
        }
        SettingsModel.shared.encryptHistory = false
        let first = manager(in: folder, load: false)
        first.history = try [ClipboardItem(content: .image(#require(NSImage(data: png(width: 400, height: 300, marked: true)))))]
        first.saveHistory()
        let marker = Data("SANECLIP-ENC1\n".utf8)
        let files = ["images", "thumbnails"].flatMap { name in
            let dir = folder.appendingPathComponent(name)
            return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map { dir.appendingPathComponent($0) }
        }
        #expect(files.count == 2)
        func allSealed() -> Bool { files.allSatisfy { (try? Data(contentsOf: $0).starts(with: marker)) == true } }
        #expect(!allSealed())

        SettingsModel.shared.encryptHistory = true
        first.saveHistory()
        let reopened = manager(in: folder)
        for _ in 0 ..< 50 where !allSealed() {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(allSealed())
        #expect(reopened.history.count == 1)
    }

    @Test("H7 old/new: copying the same text again keeps its title, tags, collection, note and pin")
    func copyingAgainKeepsDetails() throws {
        try withFolder { folder in
            let manager = manager(in: folder, load: false)
            manager.licenseService = try pro()
            let old = ClipboardItem(
                content: .text("Reply"), timestamp: Date().addingTimeInterval(-600), pasteCount: 4,
                title: "Standard reply", tags: ["work"], collection: "Support", note: "Use for late orders"
            )
            manager.history = [ClipboardItem(content: .text("Other")), old]
            manager.addItemFromService(ClipboardItem(content: .text("Reply")))
            let top = try #require(manager.history.first)
            #expect(manager.history.count == 2)
            #expect(top.title == "Standard reply")
            #expect(top.tags == ["work"])
            #expect(top.collection == "Support")
            #expect(top.note == "Use for late orders")

            // A pinned clip copied again is one clip, not two.
            let pinned = ClipboardItem(content: .text("Pinned reply"), timestamp: Date().addingTimeInterval(-600))
            manager.history = [ClipboardItem(content: .text("Other")), pinned]
            manager.pinnedItems = [pinned]
            manager.addItemFromService(ClipboardItem(content: .text("Pinned reply")))
            manager.saveHistory()
            #expect(manager.history.count { if case .text("Pinned reply") = $0.content { true } else { false } } == 1)
            #expect(manager.pinnedItems.count == 1)
            #expect(manager.pinnedItems.first?.id == manager.history.first?.id)
        }
    }

    @Test("H8 old/new: a backup brings pictures back as pictures, and Replace All keeps pins")
    func backupKeepsPicturesAndPins() throws {
        try withFolder { folder in
            let here = manager(in: folder.appendingPathComponent("here"), load: false)
            let picture = try #require(NSImage(data: png(width: 640, height: 480, marked: true)))
            let image = ClipboardItem(content: .image(picture), title: "Receipt")
            here.history = [image, ClipboardItem(content: .text("Sample"))]
            here.saveHistory()
            let file = folder.appendingPathComponent("backup.json")
            try #require(here.exportHistory()).write(to: file)

            let there = manager(in: folder.appendingPathComponent("there"), load: false)
            there.licenseService = try pro()
            let pinned = ClipboardItem(content: .text("Pinned on the new Mac"))
            there.history = [pinned]
            there.pinnedItems = [pinned]
            there.saveHistory()
            try there.importHistory(from: file, merge: false)
            let restored = try #require(there.history.first { $0.id == image.id })
            if case .image = restored.content {} else { Issue.record("the picture came back as text") }
            #expect(there.pinnedItems.map(\.id) == [pinned.id])
        }
    }

    @Test("Medium old/new: cleaning a link keeps its escapes and leaves longer text alone")
    func linkCleaning() {
        #expect(ClipboardItem.stripTrackingParams(from: "https://example.com/f?sig=a%2Bb%3D&utm_source=x")
            == "https://example.com/f?sig=a%2Bb%3D")
        let sentence = "https://example.com/?utm_source=x is the page we talked about"
        #expect(ClipboardItem.stripTrackingParams(from: sentence) == sentence)
    }

    @Test("Medium old/new: two same-size pictures with a plain top corner are different clips")
    func pictureFingerprint() throws {
        let plain = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 200, height: 120)))))
        let marked = try ClipboardItem(content: .image(#require(NSImage(data: png(width: 200, height: 120, marked: true)))))
        #expect(plain.contentHash != marked.contentHash)
    }

    @Test("Medium old/new: Clear History in the menu asks first")
    func clearHistoryAsks() throws {
        let menu = try #require(try source("SaneClipApp.swift").components(separatedBy: "@objc func clearHistoryFromMenu() {").last)
        #expect(menu.hasPrefix("\n        confirmAndClearHistory()"))
    }

    @Test("D1 and D2 old/new: privacy page and README claim only the password check that runs")
    func docsMatchTheApp() throws {
        #expect(try !source("PRIVACY.md").contains("likely passwords or payment details"))
        let readme = try source("README.md")
        #expect(!readme.contains("Auto-Purge Rules"))
        #expect(!readme.contains("Credit cards (Luhn"))
        #expect(!readme.contains("non-content app counts"))
    }
}
