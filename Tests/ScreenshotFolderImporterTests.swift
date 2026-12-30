import AppKit
@testable import SaneClip
import SwiftUI
import Testing

@MainActor
@Suite("macOS screenshot files", .serialized)
struct ScreenshotFolderImporterTests {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    @Test("A new screenshot is added once and does not touch the clipboard")
    func newScreenshotAddedOnce() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "new.png", created: Date(), marker: true)
        let before = NSPasteboard.general.changeCount
        await harness.importer.consider(file, manager: harness.manager)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
        #expect(NSPasteboard.general.changeCount == before)
    }

    @Test("An ordinary image is ignored")
    func ordinaryImageIgnored() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "photo.png", created: Date(), marker: false)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
    }

    @Test("A screenshot from before the switch is ignored")
    func oldScreenshotIgnored() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(
            png,
            name: "old.png",
            created: harness.cutoff.addingTimeInterval(-3600),
            marker: true
        )
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
    }

    @Test("A half-written file waits until it decodes")
    func halfWrittenFileWaits() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(Data(png.prefix(8)), name: "partial.png", created: Date(), marker: true)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
        try png.write(to: file, options: .atomic)
        try harness.stamp(file, created: Date())
        try harness.mark(file)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
    }

    @Test("Pause keeps the screenshot out of history")
    func pausedCaptureSkips() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "paused.png", created: Date(), marker: true)
        harness.manager.pauseCapture(minutes: 5)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
        harness.manager.resumeCapture()
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
    }

    @Test("A hand copy of the same screenshot stays one clip")
    func duplicateByHandStaysOneClip() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "hand.png", created: Date(), marker: true)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)

        let fileBoard = NSPasteboard(name: NSPasteboard.Name("com.saneclip.tests.screenshot.file.\(UUID().uuidString)"))
        fileBoard.clearContents()
        fileBoard.setString(file.absoluteString, forType: .fileURL)
        harness.manager.checkClipboardForTesting(on: fileBoard, sourceBundleID: "com.saneclip.tests", sourceAppName: "Tests")
        #expect(harness.imageCount == 1)

        let other = try Harness()
        defer { other.restore() }
        let copied = try other.write(png, name: "copied-first.png", created: Date(), marker: true)
        let imageBoard = NSPasteboard(name: NSPasteboard.Name("com.saneclip.tests.screenshot.png.\(UUID().uuidString)"))
        imageBoard.clearContents()
        imageBoard.setData(png, forType: .png)
        other.manager.checkClipboardForTesting(on: imageBoard, sourceBundleID: "com.saneclip.tests", sourceAppName: "Tests")
        let afterCopy = other.imageCount
        #expect(afterCopy == 1)
        await other.importer.consider(copied, manager: other.manager)
        #expect(other.imageCount == afterCopy)
    }

    @Test("Changing folders does not import screenshots already there")
    func folderChangeSkipsOldFiles() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let first = try harness.write(png, name: "in-a.png", created: Date(), marker: true)
        await harness.importer.consider(first, manager: harness.manager)
        #expect(harness.imageCount == 1)

        let next = try harness.makeFolder("next")
        let old = next.appendingPathComponent("already.png")
        try png.write(to: old)
        try harness.stamp(old, created: harness.cutoff.addingTimeInterval(-3600))
        try harness.mark(old)
        let fresh = next.appendingPathComponent("fresh.png")
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGNgCDgBRAAGHwIxXbOq8AAAAABJRU5ErkJggg==")!.write(to: fresh)
        try harness.stamp(fresh, created: Date())
        try harness.mark(fresh)

        harness.importer.begin(folder: next)
        await harness.importer.consider(old, manager: harness.manager)
        #expect(harness.imageCount == 1)
        await harness.importer.consider(fresh, manager: harness.manager)
        #expect(harness.imageCount == 2)

        let missing = harness.root.appendingPathComponent("moved-away", isDirectory: true)
        harness.importer.refresh(MacScreenshotSettings(savesToFile: true, directory: missing))
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.moved)
    }

    @Test("A refused or missing folder is explained")
    func accessRefusedAndMissingAreExplained() throws {
        let harness = try Harness()
        defer { harness.restore() }
        let blocked = try harness.makeFolder("blocked")
        harness.importer.directoryListing = { _ in throw CocoaError(.fileReadNoPermission) }
        harness.importer.begin(folder: blocked)
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.denied)
        #expect(harness.imageCount == 0)

        let missing = harness.root.appendingPathComponent("missing", isDirectory: true)
        harness.importer.directoryListing = { url in
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
        harness.importer.begin(folder: missing)
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.missing)
    }

    @Test("The switch is free and off until someone turns it on")
    func switchIsFreeAndOffByDefault() throws {
        ClipPreferences.current.removeObject(forKey: "importMacScreenshots")
        let fresh = SettingsModel()
        #expect(fresh.importMacScreenshots == false)

        let settings = SettingsModel.shared
        let original = settings.importMacScreenshots
        defer { settings.importMacScreenshots = original }
        let payload: [String: Any] = ["version": 1, "importMacScreenshots": true]
        try settings.importSettings(from: JSONSerialization.data(withJSONObject: payload))
        #expect(settings.importMacScreenshots == true)
        let exported = try #require(JSONSerialization.jsonObject(with: settings.exportSettings()) as? [String: Any])
        #expect(exported["importMacScreenshots"] as? Bool == true)

        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("UI/Settings/ClipboardSettingsView.swift"),
            encoding: .utf8
        )
        let toggle = "SaneClipSettingsCopy.importMacScreenshotsLabel"
        let toggleRange = try #require(source.range(of: toggle))
        let proLock = source.range(of: "if isPro {", range: toggleRange.upperBound..<source.endIndex)
        #expect(proLock != nil)
        #expect(source.distance(from: source.startIndex, to: toggleRange.lowerBound) < source.distance(from: source.startIndex, to: proLock!.lowerBound))

        let importer = ScreenshotFolderImporter(watchFiles: false)
        importer.sandboxedOverride = true
        importer.userSetEnabled(true)
        #expect(importer.statusMessage == ScreenshotFolderMessage.choose)
        #expect(importer.offersFolderChoice == true)
    }

    @Test("Two events for one screenshot add it once")
    func overlappingEventsAddOnce() async throws {
        let harness = try Harness(persisting: true)
        defer { harness.restore() }
        let settings = SettingsModel.shared
        let originalEncrypt = settings.encryptHistory
        settings.encryptHistory = false
        defer { settings.encryptHistory = originalEncrypt }
        let file = try harness.write(try widePNG(), name: "wide.png", created: Date(), marker: true)
        harness.importer.beforeAdd = {
            await harness.importer.consider(file, manager: harness.manager)
        }
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
        guard case let .image(image) = harness.manager.history.first?.content else {
            Issue.record("The screenshot was not stored")
            return
        }
        #expect(image.size.width <= 200)
        #expect(image.size.width > 0)
    }

    @Test("Pausing during text reading does not add the screenshot")
    func pauseDuringReadSkipsUntilResume() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "mid-pause.png", created: Date(), marker: true)
        harness.importer.beforeAdd = {
            harness.manager.pauseCapture(minutes: 5)
        }
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
        harness.manager.resumeCapture()
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
    }

    @Test("Turning the switch off during text reading does not add the screenshot")
    func switchOffDuringReadSkips() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "mid-off.png", created: Date(), marker: true)
        harness.importer.beforeAdd = {
            SettingsModel.shared.importMacScreenshots = false
        }
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
        SettingsModel.shared.importMacScreenshots = true
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
    }

    @Test("An already handled screenshot stays out after its record is dropped")
    func settledScreenshotStaysOut() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let older = try harness.write(
            png,
            name: "older.png",
            created: harness.cutoff.addingTimeInterval(10),
            marker: true
        )
        let newerPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGNgCDgBRAAGHwIxXbOq8AAAAABJRU5ErkJggg==")!
        let newer = try harness.write(
            newerPNG,
            name: "newer.png",
            created: harness.cutoff.addingTimeInterval(40),
            marker: true
        )
        await harness.importer.consider(older, manager: harness.manager)
        await harness.importer.consider(newer, manager: harness.manager)
        #expect(harness.imageCount == 2)
        for item in harness.manager.history {
            harness.manager.delete(item: item)
        }
        #expect(harness.imageCount == 0)
        ScreenshotDigestStore.evictRollingDigestsForTests()
        await harness.importer.consider(older, manager: harness.manager)
        await harness.importer.consider(newer, manager: harness.manager)
        #expect(harness.imageCount == 0)
    }

    @Test("A half-written older file is still added after a newer screenshot")
    func incompleteFileIsNotSettledPast() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let partial = try harness.write(
            Data(png.prefix(8)),
            name: "partial-old.png",
            created: harness.cutoff.addingTimeInterval(5),
            marker: true
        )
        let newerPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGNgCDgBRAAGHwIxXbOq8AAAAABJRU5ErkJggg==")!
        let newer = try harness.write(
            newerPNG,
            name: "after-partial.png",
            created: harness.cutoff.addingTimeInterval(20),
            marker: true
        )
        await harness.importer.consider(partial, manager: harness.manager)
        await harness.importer.consider(newer, manager: harness.manager)
        #expect(harness.imageCount == 1)
        try png.write(to: partial, options: .atomic)
        try harness.stamp(partial, created: harness.cutoff.addingTimeInterval(5))
        try harness.mark(partial)
        await harness.importer.consider(partial, manager: harness.manager)
        #expect(harness.imageCount == 2)
    }

    @Test("A sandboxed bookmark is kept when the screenshot preference cannot be read")
    func sandboxedBookmarkIsTrusted() throws {
        let harness = try Harness()
        defer { harness.restore() }
        let chosen = try harness.makeFolder("chosen")
        let bookmark = try chosen.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        ClipPreferences.current.set(bookmark, forKey: "screenshotFolderBookmark")
        defer { ClipPreferences.current.removeObject(forKey: "screenshotFolderBookmark") }
        harness.importer.sandboxedOverride = true
        let unread = harness.root.appendingPathComponent("container-desktop", isDirectory: true)
        harness.importer.refresh(MacScreenshotSettings(
            savesToFile: true,
            directory: unread,
            locationWasConfigured: false
        ))
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.watching("chosen"))

        let elsewhere = harness.root.appendingPathComponent("elsewhere", isDirectory: true)
        harness.importer.refresh(MacScreenshotSettings(
            savesToFile: true,
            directory: elsewhere,
            locationWasConfigured: true
        ))
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.moved)
    }

    @Test("Deleting the clip lets a hand copy save it again")
    func deletedClipCanBeCopiedByHand() async throws {
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "deleted.png", created: Date(), marker: true)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 1)
        for item in harness.manager.history {
            harness.manager.delete(item: item)
        }
        #expect(harness.imageCount == 0)
        let board = NSPasteboard(name: NSPasteboard.Name("com.saneclip.tests.screenshot.again.\(UUID().uuidString)"))
        board.clearContents()
        board.setString(file.absoluteString, forType: .fileURL)
        harness.manager.checkClipboardForTesting(on: board, sourceBundleID: "com.saneclip.tests", sourceAppName: "Tests")
        #expect(harness.imageCount == 1)
    }

    @Test("An oversized screenshot is reported once and not retried")
    func oversizedScreenshotIsReported() async throws {
        let settings = SettingsModel.shared
        let originalLimit = settings.maxCaptureImageBytes
        settings.maxCaptureImageBytes = 1
        defer { settings.maxCaptureImageBytes = originalLimit }
        let harness = try Harness()
        defer { harness.restore() }
        let file = try harness.write(png, name: "big.png", created: Date(), marker: true)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
        #expect(harness.importer.statusMessage == ScreenshotFolderMessage.tooLarge)
        await harness.importer.consider(file, manager: harness.manager)
        #expect(harness.imageCount == 0)
    }

    @Test("Turning the switch back on ignores screenshots from while it was off")
    func enablingAgainStartsFromNow() throws {
        let settings = SettingsModel.shared
        let original = settings.importMacScreenshots
        let originalAt = settings.importMacScreenshotsEnabledAt
        defer {
            settings.importMacScreenshots = original
            settings.importMacScreenshotsEnabledAt = originalAt
        }
        settings.importMacScreenshots = false
        settings.importMacScreenshotsEnabledAt = Date(timeIntervalSince1970: 1_000_000)
        let payload: [String: Any] = ["version": 1, "importMacScreenshots": true]
        try settings.importSettings(from: JSONSerialization.data(withJSONObject: payload))
        let enabledAt = try #require(settings.importMacScreenshotsEnabledAt)
        #expect(enabledAt.timeIntervalSince1970 > 1_000_000)
        #expect(Date().timeIntervalSince(enabledAt) < 60)
    }

    @Test("Render the screenshot switch when a picture was asked for")
    func renderScreenshotSwitch() throws {
        let marker = URL(fileURLWithPath: "/tmp/saneclip-settings-pic/REQUEST")
        let marked = try? String(contentsOf: marker, encoding: .utf8)
        let rawValue = ProcessInfo.processInfo.environment["SANECLIP_SCREENSHOT_DIR"]
            ?? ProcessInfo.processInfo.environment["TEST_RUNNER_SANECLIP_SCREENSHOT_DIR"]
            ?? marked
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
        let output = URL(fileURLWithPath: NSString(string: raw).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let settings = SettingsModel.shared
        let originalSwitch = settings.importMacScreenshots
        settings.importMacScreenshots = false
        defer { settings.importMacScreenshots = originalSwitch }
        ScreenshotFolderImporter.shared.stop()
        ScreenshotFolderImporter.shared.clearStatusForPreview()
        let view = ClipboardSettingsView(licenseService: nil)
            .preferredColorScheme(.dark)
            .frame(width: 760, height: 2400)
        try render(view, size: CGSize(width: 760, height: 2400), to: output.appendingPathComponent("settings-add-macos-screenshots.png"))
    }
}

@MainActor
private struct Harness {
    let root: URL
    let folder: URL
    let manager: ClipboardManager
    let importer: ScreenshotFolderImporter
    let cutoff: Date
    private let previousManager: ClipboardManager?
    private let originalSwitch: Bool
    private let originalCutoff: Date?

    var imageCount: Int {
        manager.history.filter {
            if case .image = $0.content { return true }
            return false
        }.count
    }

    init(persisting: Bool = false) throws {
        cutoff = Date().addingTimeInterval(-30)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("saneclip-shots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = root.appendingPathComponent("Shots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        previousManager = ClipboardManager.shared
        let storage = persisting ? root.appendingPathComponent("store", isDirectory: true) : nil
        if let storage {
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        }
        manager = ClipboardManager(
            startMonitoring: false,
            loadPersistedState: false,
            persistenceEnabled: persisting,
            storageDirectory: storage
        )
        ClipboardManager.shared = manager
        ScreenshotDigestStore.resetForTests()
        originalSwitch = SettingsModel.shared.importMacScreenshots
        originalCutoff = SettingsModel.shared.importMacScreenshotsEnabledAt
        SettingsModel.shared.importMacScreenshots = true
        SettingsModel.shared.importMacScreenshotsEnabledAt = cutoff
        importer = ScreenshotFolderImporter(watchFiles: false)
        importer.begin(folder: folder)
    }

    func restore() {
        importer.stop()
        SettingsModel.shared.importMacScreenshots = originalSwitch
        SettingsModel.shared.importMacScreenshotsEnabledAt = originalCutoff
        ClipboardManager.shared = previousManager
        try? FileManager.default.removeItem(at: root)
    }

    func makeFolder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func write(_ data: Data, name: String, created: Date, marker: Bool) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        try stamp(url, created: created)
        if marker { try mark(url) }
        return url
    }

    func stamp(_ url: URL, created: Date) throws {
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)
    }

    func mark(_ url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        let result = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return -1 }
                return setxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", base, buffer.count, 0, 0)
            }
        }
        #expect(result == 0)
    }
}

@MainActor
private func widePNG() throws -> Data {
    let image = NSImage(size: NSSize(width: 400, height: 8))
    image.lockFocus()
    NSColor.systemRed.setFill()
    NSBezierPath.fill(NSRect(x: 0, y: 0, width: 400, height: 8))
    image.unlockFocus()
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

@MainActor
private func render(_ view: some View, size: CGSize, to url: URL) throws {
    let controller = NSHostingController(rootView: view.frame(width: size.width, height: size.height))
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.displayIfNeeded()
    controller.view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    let renderView = controller.view
    guard let bitmap = renderView.bitmapImageRepForCachingDisplay(in: renderView.bounds) else {
        Issue.record("Could not render the settings picture")
        return
    }
    renderView.cacheDisplay(in: renderView.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        Issue.record("Could not encode the settings picture")
        return
    }
    try data.write(to: url, options: .atomic)
    window.orderOut(nil)
}
