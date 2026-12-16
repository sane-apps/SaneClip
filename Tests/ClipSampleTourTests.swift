import AppKit
import Foundation
@testable import SaneClip
import Testing

struct ClipSampleTourTests {
    @Test("Only an explicitly recovered example populates the sample reply")
    func sampleRecovery() {
        var sample = ClipSample()
        sample.next()
        #expect(sample.step == .history)
        #expect(sample.reply == nil)
        sample.recovered = .address
        sample.next()
        #expect(sample.step == .tools)
        #expect(sample.reply?.contains("14 Maple Street") == true)
        sample.next()
        #expect(sample.step == .privacy)
        sample.back()
        sample.back()
        sample.recovered = .room
        #expect(sample.reply?.contains("14 Maple Street") == false)
        #expect(sample.reply?.contains("Room 204") == true)
        #expect(ClipSample().recovered == nil)
    }

    @MainActor
    @Test("Only stored clips qualify for the one-time recovery event")
    func firstRecovery() throws {
        let suite = "SaneClipTests.Recovery.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!ClipboardManager.markFirstReuse(defaults: defaults, isStored: { false }))
        #expect(ClipboardManager.markFirstReuse(defaults: defaults, isStored: { true }))
        #expect(!ClipboardManager.markFirstReuse(defaults: defaults, isStored: { true }))
        #expect(defaults.bool(forKey: "SaneApps.EventTracker.logged.saneclip.first_value_action"))
    }

    @MainActor
    @Test("In-memory capture fixtures leave the system clipboard alone")
    func noClipboardChangesDuringCapture() throws {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        let count = NSPasteboard.general.changeCount
        try manager.importCapturedText("Sample only")
        #expect(manager.history.first?.preview == "Sample only")
        #expect(NSPasteboard.general.changeCount == count)
    }

    @Test("The tour has no access to clipboard history, app sync, or event payloads")
    func sampleIsolation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("UI/ClipSampleTour.swift"), encoding: .utf8)
        for name in ["NSPasteboard", "ClipboardManager", "SyncCoordinator", "SnippetManager", "EventTracker"] {
            #expect(!source.contains(name))
        }
        let manager = try String(contentsOf: root.appendingPathComponent("Core/ClipboardManager.swift"), encoding: .utf8)
        #expect(manager.components(separatedBy: "notifyUser: true, fromCapture: true").count == 3)
        #expect(manager.contains("if !fromCapture { recordHistoryReuse(item) }"))
        #expect(manager.contains("guard persistenceEnabled, !usesIsolatedStorage else { return }"))
        let capture = try #require(manager.components(separatedBy: "func addItem(").last)
        let body = try #require(capture.components(separatedBy: "private func recordHistoryReuse").first)
        #expect(!body.contains("recordHistoryReuse(item)"))
    }
}
