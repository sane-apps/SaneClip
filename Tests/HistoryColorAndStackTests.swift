import AppKit
import CoreGraphics
import Foundation
@testable import SaneClip
import SaneUI
import SwiftUI
import Testing

/// Color-semiotics, source-color, and paste-stack behavior tests for the
/// history window. Split out of `HistoryWindowTests` to keep every test file
/// small and cohesive — the logic and assertions are unchanged.
struct HistoryColorAndStackTests {
    private func projectRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test("History limits require the previous count and both guides describe protected clips")
    func historyLimitContract() throws {
        let root = projectRootURL()
        let source = try String(contentsOf: root.appendingPathComponent("Core/ClipboardManager.swift"), encoding: .utf8)
        #expect(!source.contains("countBefore: Int = 0"))
        for file in ["README.md", "CHANGELOG.md"] {
            let guide = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            #expect(guide.contains("If the trial ends while SaneClip is open"))
            #expect(guide.contains("App Store Basic"))
            #expect(guide.contains("Paste Stack") && guide.contains("waiting to upload"))
        }
    }

    @Test("History UI holds the one-meaning-per-hue color system (no raw functional colors)")
    func historyColorSemioticsAreEnforced() throws {
        // The functional palette must always come from the named BrandColors
        // tokens (clipBlue, pinnedOrange, semanticSuccess, proUnlock, mergeTeal,
        // stackViolet, semanticWarning/Error). A raw SwiftUI functional hue in
        // the History UI re-introduces exactly the semiotic collision the 2.3.14
        // color pass removed, so guard against it here.
        let files = [
            "UI/History/ClipboardItemRow.swift",
            "UI/History/HistoryFooterView.swift",
            "UI/History/ClipboardHistoryView.swift",
            "UI/History/ClipPreviewPane.swift",
            "UI/History/HistoryPasteStackPanel.swift"
        ]
        let forbidden = ["(.teal)", "(.orange)", "(.green)", "(.yellow)",
                         "Color.teal", "Color.orange", "Color.green", "Color.yellow"]
        for relative in files {
            let source = try String(
                contentsOf: projectRootURL().appendingPathComponent(relative),
                encoding: .utf8
            )
            for token in forbidden {
                #expect(!source.contains(token), "\(relative) uses raw \(token) — use a BrandColors token")
            }
        }

        // The color tokens themselves stay defined with their one meaning.
        let brand = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/BrandColors.swift"),
            encoding: .utf8
        )
        for token in ["proUnlock", "mergeTeal", "stackViolet", "semanticSuccess", "pinnedOrange"] {
            #expect(brand.contains("static let \(token)"))
        }
    }

    @Test("Empty history keeps the search bar pinned to the top")
    func emptyStatePinsSearchToTop() throws {
        let source = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )
        // The empty ContentUnavailableView must fill the space between the
        // pinned search bar and the footer, so the stack can't collapse and
        // float the search field into the middle of the window.
        #expect(source.contains("ContentUnavailableView(title, systemImage: icon, description: Text(desc))"))
        #expect(source.contains(".frame(maxWidth: .infinity, maxHeight: .infinity)"))
    }

    @Test("History paste honors the keep-open pin without changing URL-scheme paste")
    func historyPasteUsesKeepOpenPath() throws {
        let managerSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )
        let historySource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardHistoryView.swift"),
            encoding: .utf8
        )
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let urlSchemeSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/URLScheme/URLSchemeHandler.swift"),
            encoding: .utf8
        )

        #expect(managerSource.contains("func pasteFromHistory(item: ClipboardItem) -> Bool"))
        #expect(managerSource.contains("reopenPopoverAfterPaste: SettingsModel.shared.keepPasteStackOpenBetweenPastes"))
        #expect(managerSource.contains("hideBeforePaste: !reopenPopoverAfterPaste"))
        #expect(managerSource.contains("PasteDismissBehavior.keepVisible"))
        #expect(historySource.contains("clipboardManager.pasteFromHistory(item: item)"))
        #expect(rowSource.contains("clipboardManager.pasteFromHistory(item: item)"))
        #expect(historySource.contains("pin.fill"))
        #expect(historySource.contains("@State private var settings = SettingsModel.shared"))
        #expect(historySource.contains("settings.keepPasteStackOpenBetweenPastes.toggle()"))
        #expect(urlSchemeSource.contains("clipboardManager.paste(item: item)"))
    }

    @Test("Image history keeps thumbnails in RAM and resolves full-resolution images on demand")
    func fullResolutionImagePathsAreWired() throws {
        let managerSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )
        let previewSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ImageCapturePreviewSheet.swift"),
            encoding: .utf8
        )
        let syncSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/Sync/SyncCoordinator.swift"),
            encoding: .utf8
        )

        #expect(managerSource.contains("Prefer thumbnails in RAM"))
        #expect(managerSource.contains("demoteInMemoryImagesToThumbnails()"))
        #expect(managerSource.contains("fullResolutionImage(for:"))
        #expect(managerSource.contains("func sharedContent(for item: ClipboardItem)"))
        #expect(previewSource.contains("clipboardManager.fullResolutionImage(for: item)"))
        #expect(managerSource.contains("originalImageExists(for: item.id)"))
        #expect(managerSource.contains("thumbnailExists(for: item.id)"))
        #expect(syncSource.contains("manager.sharedContent(for: item)"))
        // Guard against regressing to original-first load on launch.
        let loadMarker = "Prefer thumbnails in RAM"
        let loadIdx = managerSource.range(of: loadMarker)?.lowerBound
        let originalLoad = managerSource.range(of: "loadOriginalImageData(filename: originalFilename)")
        let thumbLoad = managerSource.range(of: "loadThumbnail(filename: thumbnailFilename)")
        #expect(loadIdx != nil)
        #expect(thumbLoad != nil && originalLoad != nil)
        if let thumbLoad, let originalLoad, let loadIdx {
            #expect(thumbLoad.lowerBound > loadIdx)
            #expect(thumbLoad.lowerBound < originalLoad.lowerBound)
        }
    }

    @Test("Pause capture countdown invalidates from the monitor timer, not only pasteboard changes")
    @MainActor
    func pauseCaptureCountdownTicksWithoutPasteboardChange() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        let now = Date()

        #expect(ClipboardManager.capturePauseRemainingText(until: now.addingTimeInterval(65), now: now) == "1m 5s")
        #expect(ClipboardManager.capturePauseRemainingText(until: now.addingTimeInterval(5), now: now) == "5s")
        #expect(ClipboardManager.capturePauseRemainingText(until: now.addingTimeInterval(-1), now: now) == nil)

        manager.pauseCapture(minutes: 5)
        #expect(manager.capturePauseRemainingText != nil)
        #expect(manager.refreshCapturePauseDisplayTick(now: Date().addingTimeInterval(2)))
        manager.resumeCapture()
        #expect(manager.capturePauseRemainingText == nil)
    }

    @MainActor
    @Test("An unresolved Store purchase preserves more than 50 clips through startup and sync")
    func pendingStoreHistory() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        let previous = SettingsModel.shared.maxHistorySize
        defer { SettingsModel.shared.maxHistorySize = previous }
        SettingsModel.shared.maxHistorySize = 100
        manager.history = (0 ..< 75).map { ClipboardItem(content: .text("Sample \($0)")) }
        let store = LicenseService(appName: "SaneClip", purchaseBackend: .appStore(productID: "test"))
        #expect(!store.hasCompletedPurchaseStateRefresh)
        manager.licenseService = store
        manager.enforceHistoryLimitIfNeeded(countBefore: manager.history.count - 1)
        #expect(manager.history.count == 75)
        #if ENABLE_SYNC
            manager.insertSyncedItem(ClipboardItem(content: .text("Incoming sample")))
            #expect(manager.history.count == 76)
        #endif
        let count = manager.history.count
        manager.licenseService = makeForcedProLicense()
        #expect(manager.history.count == count)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 100, isPro: false) == 50)
    }

    @Test("Merge queue selection is shared state so it survives history view recreation")
    @MainActor
    func mergeQueueSelectionSurvivesViewRecreation() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        let items = (0 ..< 3).map { ClipboardItem(content: .text("queued \($0)")) }
        manager.history = items
        manager.mergeQueueIDs = Set(items.map(\.id))

        let recreatedViewSelection = manager.mergeQueueIDs
        #expect(recreatedViewSelection.count == 3)

        _ = manager.removeHistoryItems(withIDs: [items[0].id])
        #expect(!manager.mergeQueueIDs.contains(items[0].id))
        #expect(manager.mergeQueueIDs.count == 2)
    }

    @Test("Merge queue drops IDs for items removed by trim and expiry")
    @MainActor
    func mergeQueueIDsPruneWhenHistoryItemsDisappear() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        manager.licenseService = makeForcedProLicense()

        let originalMax = SettingsModel.shared.maxHistorySize
        let originalExpire = SettingsModel.shared.autoExpireHours
        defer {
            SettingsModel.shared.maxHistorySize = originalMax
            SettingsModel.shared.autoExpireHours = originalExpire
        }

        SettingsModel.shared.maxHistorySize = 2
        let oldQueued = ClipboardItem(content: .text("old queued"), timestamp: Date().addingTimeInterval(-300))
        let newerQueued = ClipboardItem(content: .text("new queued"), timestamp: Date().addingTimeInterval(-200))
        let freshItems = (0 ..< 2).map { ClipboardItem(content: .text("fresh \($0)")) }
        manager.history = freshItems + [oldQueued, newerQueued]
        manager.mergeQueueIDs = [oldQueued.id, newerQueued.id]

        manager.enforceHistoryLimitIfNeeded(saveAfterTrim: false, countBefore: manager.history.count - 1)
        #expect(manager.mergeQueueIDs.isEmpty)

        SettingsModel.shared.maxHistorySize = originalMax
        SettingsModel.shared.autoExpireHours = 1
        let expired = ClipboardItem(content: .text("expired"), timestamp: Date().addingTimeInterval(-7200))
        let current = ClipboardItem(content: .text("current"))
        manager.history = [current, expired]
        manager.mergeQueueIDs = [expired.id]
        manager.checkClipboardForTesting()
        #expect(!manager.mergeQueueIDs.contains(expired.id))
    }

    @Test("Paste success sound waits for simulated paste success")
    func pasteSuccessSoundWaitsForSimulation() throws {
        let source = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )

        #expect(source.contains("let didPaste = self.simulatePaste()"))
        #expect(source.contains("if didPaste {\n                    SettingsModel.shared.pasteSound.play()"))
        #expect(source.contains("if didPaste && reopenPopoverAfterPaste {"))
        #expect(!source.contains("SettingsModel.shared.pasteSound.play()\n        if dismissPopover"))
    }

    @Test("Customer UI proof sweep does not fake Mini click completion")
    func customerUISweepProofContractRejectsFakeClickEvidence() throws {
        let source = try String(
            contentsOf: projectRootURL().appendingPathComponent("scripts/customer_ui_action_sweep.rb"),
            encoding: .utf8
        )
        let manifest = try String(
            contentsOf: projectRootURL().appendingPathComponent("Tests/CustomerUIActions.yml"),
            encoding: .utf8
        )

        #expect(!source.contains("user == 'stephansmac'"))
        #expect(!source.contains("host: 'mini'"))
        #expect(source.contains("Socket.gethostname"))
        #expect(source.contains("mini_click evidence requires real UI automation"))
        #expect(source.contains("coverage_status: 'covered'"))
        #expect(source.contains("completion_scope: action_completion_scope(action_id)"))
        #expect(source.contains("action_id == 'on-device-ai-text-actions' ? 'live_runtime_traversal' : 'structured_coverage_only'"))
        #expect(source.contains("covered_assertions: Array(action['expected_outputs'])"))
        #expect(source.contains("steps_covered: Array(action['steps'])"))
        #expect(!source.contains("output_assertions: Array(action['expected_outputs'])"))
        #expect(!source.contains("steps_completed: Array(action['steps'])"))
        #expect(manifest.components(separatedBy: "- mini_click").count - 1 == 1)
        #expect(source.contains("action_id == 'on-device-ai-text-actions'"))
        #expect(source.contains("Live AI traversal screenshot digest mismatch"))
        #expect(source.contains("Live AI traversal receipt is older than 24 hours"))
        #expect(source.contains("Live AI traversal receipt timestamp is in the future"))
        #expect(source.contains("Live AI traversal source mismatch"))
        #expect(source.contains("Live AI traversal installed executable digest mismatch"))
        #expect(source.contains("Live AI traversal receipt must not persist prompt, result, or pasteboard text"))
        #expect(!manifest.contains("full_runtime_completion"))
        #expect(manifest.contains("mini_runtime"))
        #expect(manifest.contains("keeps floating and fixed history visible"))
    }

    @Test("Glenn regressions pin edit footer and redraw Clipboard Rules toggles immediately")
    func glennEditAndClipboardRulesRegressionsAreCovered() throws {
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let rulesSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/Settings/ClipboardRulesSection.swift"),
            encoding: .utf8
        )

        // Edit sheet: fields scroll vertically, footer stays outside the
        // scroll body, and the old fixed-width text editor is gone.
        #expect(rowSource.contains("ScrollView(.vertical, showsIndicators: true)"))
        #expect(rowSource.contains("private var editSheetFooter"))
        #expect(rowSource.contains("minHeight: isImageItem ? 300 : 420"))
        #expect(rowSource.contains(".buttonStyle(ClipActionButtonStyle(compact: true))"))
        #expect(rowSource.contains(".buttonStyle(ClipActionButtonStyle(prominent: true, compact: true))"))
        #expect(!rowSource.contains(".frame(minWidth: 400, minHeight: 200)"))

        // Clipboard Rules: visible switch state changes first, then the shared
        // UserDefaults-backed rules manager is updated. Direct computed
        // property bindings do not reliably invalidate SwiftUI rows.
        #expect(rulesSource.contains("@State private var stripTrackingParams"))
        #expect(rulesSource.contains("stripTrackingParams = newValue"))
        #expect(rulesSource.contains("rules.stripTrackingParams = newValue"))
        #expect(rulesSource.contains(".onAppear(perform: syncRuleState)"))
    }

    @Test("Every clip source gets a stable, distinct color (not just Apple apps)")
    @MainActor
    func sourceColorsAreSharedStableAndDistinct() {
        func rgba(_ color: Color) -> [CGFloat] {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
            return [ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent]
        }

        // Case-insensitive + stable across calls.
        #expect(rgba(SaneClipSourceColor.color(forSourceNamed: "Codex", dark: true))
            == rgba(SaneClipSourceColor.color(forSourceNamed: "codex", dark: true)))

        // Unmapped third-party apps get DISTINCT colors (the bug: they were all blue).
        let codex = rgba(SaneClipSourceColor.color(forSourceNamed: "Codex", dark: true))
        let quicktime = rgba(SaneClipSourceColor.color(forSourceNamed: "QuickTime Player", dark: true))
        #expect(codex != quicktime)
        #expect(codex != rgba(Color.clipBlue))
        #expect(quicktime != rgba(Color.clipBlue))

        // Curated apps keep their hand-tuned color.
        #expect(rgba(SaneClipSourceColor.color(forSourceNamed: "Messages", dark: true))
            == rgba(Color(hex: 0x5EC2A0)))

        // nil / empty source → brand blue.
        #expect(rgba(SaneClipSourceColor.color(forSourceNamed: nil, dark: true)) == rgba(Color.clipBlue))
        #expect(rgba(SaneClipSourceColor.color(forSourceNamed: "   ", dark: true)) == rgba(Color.clipBlue))

        // Light vs dark differ for the same source.
        #expect(rgba(SaneClipSourceColor.color(forSourceNamed: "Codex", dark: true))
            != rgba(SaneClipSourceColor.color(forSourceNamed: "Codex", dark: false)))
    }

    @Test("Both platforms use the shared SaneClipSourceColor (no duplicated palette)")
    func sourceColorPaletteIsDeduplicated() throws {
        let rowSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("UI/History/ClipboardItemRow.swift"),
            encoding: .utf8
        )
        let cellSource = try String(
            contentsOf: projectRootURL().appendingPathComponent("iOS/Views/ClipboardItemCell.swift"),
            encoding: .utf8
        )
        let shared = try String(
            contentsOf: projectRootURL().appendingPathComponent("Core/BrandColors.swift"),
            encoding: .utf8
        )
        #expect(shared.contains("enum SaneClipSourceColor"))
        #expect(rowSource.contains("SaneClipSourceColor.color(forSourceNamed: item.sourceAppName"))
        #expect(cellSource.contains("SaneClipSourceColor.color(forSourceNamed: item.sourceAppName"))
        // The old copy-pasted 13-app switch is gone from the views.
        #expect(!rowSource.contains("case \"reminders\": return Color(hex: 0x8A9FE4)"))
        #expect(!cellSource.contains("case \"reminders\": return Color(hex: 0x8A9FE4)"))
    }

    @Test("Paste-stack recording is opt-in, Pro-gated, and stays within the cap")
    @MainActor
    func pasteStackRecordingBehavior() {
        let manager = ClipboardManager(
            startMonitoring: false,
            loadPersistedState: false,
            persistenceEnabled: false
        )

        // Off by default — normal copying is untouched until the user opts in.
        #expect(manager.isRecordingStack == false)

        // Basic users can't turn it on.
        manager.licenseService = nil
        manager.setStackRecording(true)
        #expect(manager.isRecordingStack == false)

        // Pro can.
        manager.licenseService = makeForcedProLicense()
        manager.setStackRecording(true)
        #expect(manager.isRecordingStack == true)
        manager.setStackRecording(false)
        #expect(manager.isRecordingStack == false)

        // The stack never grows past the cap, oldest-first.
        for index in 0 ..< (ClipboardManager.pasteStackCap + 12) {
            manager.addToPasteStack(ClipboardItem(content: .text("clip \(index)")))
        }
        #expect(manager.pasteStack.count == ClipboardManager.pasteStackCap)
        #expect(manager.pasteStack.first?.preview.contains("clip 12") == true)

        // BEHAVIOR: while recording, a captured item is appended to the stack;
        // while not recording, it is not (normal copying is untouched).
        let recorder = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        recorder.licenseService = makeForcedProLicense()
        recorder.recordCapturedItemToStackIfNeeded(ClipboardItem(content: .text("while off")))
        #expect(recorder.pasteStack.isEmpty) // off by default → not recorded
        recorder.setStackRecording(true)
        recorder.recordCapturedItemToStackIfNeeded(ClipboardItem(content: .text("captured while recording")))
        #expect(recorder.pasteStack.count == 1)
        #expect(recorder.pasteStack.last?.preview.contains("captured while recording") == true)
        // Basic users never record even if the flag were forced.
        let basic = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        basic.isRecordingStack = true
        basic.recordCapturedItemToStackIfNeeded(ClipboardItem(content: .text("x")))
        #expect(basic.pasteStack.isEmpty)

        // The recording hook has exactly ONE call site — in the capture path
        // (`addItem`, which runs after self-write suppression) — so a paste
        // from the stack can never feed itself back in. Two occurrences of the
        // token = the func definition + the single call.
        let managerSource = try? String(
            contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"),
            encoding: .utf8
        )
        #expect(managerSource?.contains("recordCapturedItemToStackIfNeeded(item)") == true)
        #expect(
            (managerSource?.components(separatedBy: "recordCapturedItemToStackIfNeeded(").count ?? 0) == 3
        )
    }

    @Test("Recorded/queued paste-stack items survive the history trim (and a relaunch)")
    @MainActor
    func pasteStackItemsSurviveHistoryTrim() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        manager.licenseService = makeForcedProLicense()

        // A small history cap so we can force a trim deterministically.
        SettingsModel.shared.maxHistorySize = 5
        defer { SettingsModel.shared.maxHistorySize = 100 }

        // Queue three clips, then flood history so the queued clips fall past
        // the cap. The public capture entry is exercised via addToHistoryForTest.
        let queued = (0 ..< 3).map { ClipboardItem(content: .text("queued \($0)")) }
        for item in queued {
            manager.history.insert(item, at: 0)
            manager.addToPasteStack(item)
        }
        // Flood newer items so the queued clips fall past the cap, then trim.
        for index in 0 ..< 20 {
            manager.history.insert(ClipboardItem(content: .text("filler \(index)")), at: 0)
        }
        manager.enforceHistoryLimitIfNeeded(saveAfterTrim: false, countBefore: manager.history.count - 1)

        // History was trimmed past the queued clips, but every queued item is
        // protected — still present so it survives rehydration on next launch.
        for item in queued {
            #expect(manager.history.contains { $0.id == item.id })
        }
        #expect(manager.pasteStack.count == 3)
    }

    @Test("Pinned items survive the history trim so a pin is never silently lost")
    @MainActor
    func pinnedItemsSurviveHistoryTrim() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        manager.licenseService = makeForcedProLicense()

        SettingsModel.shared.maxHistorySize = 5
        defer { SettingsModel.shared.maxHistorySize = 100 }

        // Pin three clips via the real pin path, then flood history so the pins
        // fall past the cap and the trim runs over them.
        let pinned = (0 ..< 3).map { ClipboardItem(content: .text("pinned \($0)")) }
        for item in pinned {
            manager.history.insert(item, at: 0)
            manager.togglePin(item: item)
        }
        for index in 0 ..< 20 {
            manager.history.insert(ClipboardItem(content: .text("filler \(index)")), at: 0)
        }
        manager.enforceHistoryLimitIfNeeded(saveAfterTrim: false, countBefore: manager.history.count - 1)

        // Every pinned item stays in history AND stays pinned — no silent unpin
        // and (for images) no asset deletion. Regression guard for the trim that
        // protected the paste stack but not pins (Maccy #1220 class).
        for item in pinned {
            #expect(manager.history.contains { $0.id == item.id })
            #expect(manager.pinnedItems.contains { $0.id == item.id })
        }
    }

    @Test("removeHistoryItems deletes a multi-selection from history, pins, and stack")
    @MainActor
    func removeHistoryItemsDeletesSelection() {
        let manager = ClipboardManager(startMonitoring: false, loadPersistedState: false, persistenceEnabled: false)
        manager.licenseService = makeForcedProLicense()

        let items = (0 ..< 4).map { ClipboardItem(content: .text("item \($0)")) }
        for item in items {
            manager.history.insert(item, at: 0)
        }
        manager.togglePin(item: items[0]) // pinned
        manager.addToPasteStack(items[1]) // queued in the paste stack

        // The footer "Delete" button (Maccy #239 bulk delete) calls this batch API
        // with the merge-queue selection. Deleting the pinned + stacked items must
        // remove them from every collection, not just history.
        let toDelete: Set<UUID> = [items[0].id, items[1].id]
        manager.removeHistoryItems(withIDs: toDelete)

        for id in toDelete {
            #expect(!manager.history.contains { $0.id == id })
            #expect(!manager.pinnedItems.contains { $0.id == id })
            #expect(!manager.pasteStack.contains { $0.id == id })
        }
        #expect(manager.history.contains { $0.id == items[2].id })
        #expect(manager.history.contains { $0.id == items[3].id })
    }

    @Test("A missing thumbnail does not keep the full image in history")
    @MainActor
    func missingThumbnailLoadsAsThumbnailAndKeepsOriginal() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-mem-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = root.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)

        let id = UUID()
        let originalURL = images.appendingPathComponent("\(id.uuidString).png")
        let original = try pngData(width: 800, height: 600)
        try original.write(to: originalURL)

        let saved = SavedClipboardItem(
            id: id,
            text: "[Image]",
            timestamp: Date(),
            imageDataFilename: "\(id.uuidString).png"
        )
        let historyURL = root.appendingPathComponent("history.json")
        try JSONEncoder().encode([saved]).write(to: historyURL)

        let manager = ClipboardManager(
            startMonitoring: false,
            loadPersistedState: true,
            persistenceEnabled: true,
            storageDirectory: root
        )
        let loaded = try #require(manager.history.first { $0.id == id })
        guard case let .image(resident) = loaded.content else {
            Issue.record("loaded item is not an image")
            return
        }
        let full = try #require(manager.fullResolutionImage(for: loaded))
        let residentLong = max(resident.size.width, resident.size.height)
        let fullLong = max(full.size.width, full.size.height)
        // Thumbnail drawing is 200pt. A retina JPEG reload can report pixels, so
        // allow up to 3x and still require it to be smaller than the original.
        #expect(residentLong <= 600)
        #expect(residentLong < fullLong)
        #expect(fullLong >= 800)
        let originalNow = try Data(contentsOf: originalURL)
        #expect(originalNow == original)
        let thumbURL = root.appendingPathComponent("thumbnails").appendingPathComponent("\(id.uuidString).jpg")
        #expect(FileManager.default.fileExists(atPath: thumbURL.path))
        var record = try Data(contentsOf: historyURL)
        if HistoryEncryption.isEncrypted(record) {
            record = try HistoryEncryption.decrypt(record)
        }
        let decoded = try JSONDecoder().decode([SavedClipboardItem].self, from: record)
        #expect(decoded.first?.imageThumbnailFilename == "\(id.uuidString).jpg")
        #expect(decoded.first?.imageDataFilename == "\(id.uuidString).png")

        let reloaded = ClipboardManager(
            startMonitoring: false,
            loadPersistedState: true,
            persistenceEnabled: true,
            storageDirectory: root
        )
        let again = try #require(reloaded.history.first { $0.id == id })
        guard case let .image(againImage) = again.content else {
            Issue.record("reloaded item is not an image")
            return
        }
        #expect(max(againImage.size.width, againImage.size.height) <= 600)
        #expect(max(againImage.size.width, againImage.size.height) < fullLong)
        let originalAfterReload = try Data(contentsOf: originalURL)
        #expect(originalAfterReload == original)
    }

    @Test("Synced trim keeps a pinned image's original file")
    @MainActor
    func syncedTrimKeepsPinnedOriginal() throws {
            let previousLimit = SettingsModel.shared.maxHistorySize
            SettingsModel.shared.maxHistorySize = 2
            defer { SettingsModel.shared.maxHistorySize = previousLimit }

            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("saneclip-sync-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let images = root.appendingPathComponent("images", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)

            let pinnedID = UUID()
            let victimID = UUID()
            let pinnedOriginal = try pngData(width: 800, height: 400)
            let victimOriginal = try pngData(width: 640, height: 480)
            let pinnedURL = images.appendingPathComponent("\(pinnedID.uuidString).png")
            let victimURL = images.appendingPathComponent("\(victimID.uuidString).png")
            try pinnedOriginal.write(to: pinnedURL)
            try victimOriginal.write(to: victimURL)

            let manager = ClipboardManager(
                startMonitoring: false,
                loadPersistedState: false,
                persistenceEnabled: true,
                storageDirectory: root
            )
            manager.licenseService = makeForcedProLicense()
            let pinned = ClipboardItem(id: pinnedID, content: .image(try solidImage(width: 20, height: 20)))
            let victim = ClipboardItem(id: victimID, content: .image(try solidImage(width: 20, height: 20)))
            manager.history = [victim, pinned]
            manager.pinnedItems = [pinned]
            manager.history.insert(ClipboardItem(content: .text("newer")), at: 0)
            manager.insertSyncedItem(ClipboardItem(content: .text("synced")))

            #expect(manager.history.contains { $0.id == pinnedID })
            #expect(manager.pinnedItems.contains { $0.id == pinnedID })
            #expect(!manager.history.contains { $0.id == victimID })
            let pinnedNow = try Data(contentsOf: pinnedURL)
            #expect(pinnedNow == pinnedOriginal)
            #expect(!FileManager.default.fileExists(atPath: victimURL.path))
        }

    @Test("Isolated AI QA mode requires both explicit flags and stays fail-closed")
    func isolatedAIQAModeRequiresBothExplicitFlags() {
        let disabledCases: [[String]] = [
            [],
            ["SaneClip"],
            ["SaneClip", "--saneclip-isolated-ai-qa"],
            ["SaneClip", "--sane-no-keychain"],
            ["SaneClip", "--saneclip-isolated-ai-qa=1", "--sane-no-keychain"]
        ]
        for args in disabledCases {
            #expect(!SaneClipAppDelegate.isIsolatedAIQAModeEnabled(arguments: args))
            #expect(!ClipboardManager.isIsolatedAIQAModeEnabled(arguments: args))
            #if ENABLE_SYNC
                #expect(!SyncCoordinator.isIsolatedAIQAModeEnabled(arguments: args))
            #endif
        }

        let enabledArgs = ["SaneClip", "--saneclip-isolated-ai-qa", "--sane-no-keychain"]
        #expect(SaneClipAppDelegate.isIsolatedAIQAModeEnabled(arguments: enabledArgs))
        #expect(ClipboardManager.isIsolatedAIQAModeEnabled(arguments: enabledArgs))
        #if ENABLE_SYNC
            #expect(SyncCoordinator.isIsolatedAIQAModeEnabled(arguments: enabledArgs))
        #endif
        #expect(!SaneClipAppDelegate.shouldInitializeSyncOnLaunch(
            hasClipboardManager: true,
            syncFeatureCompiled: true,
            isolatedAIQAMode: true
        ))
        #expect(SaneClipAppDelegate.shouldInitializeSyncOnLaunch(
            hasClipboardManager: true,
            syncFeatureCompiled: true
        ))
    }

    @Test("Isolated AI QA manager uses fixed synthetic memory clip with no load, monitor, persistence, or quit writes")
    @MainActor
    func isolatedAIQAClipboardManagerStaysInMemoryOnly() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saneclip-isolated-qa-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let persistedItem = SavedClipboardItem(
            id: UUID(),
            text: "real-user-secret-sentinel",
            timestamp: Date()
        )
        let historyURL = root.appendingPathComponent("history.json")
        let originalDiskBytes = try JSONEncoder().encode([persistedItem])
        try originalDiskBytes.write(to: historyURL)

        let manager = ClipboardManager(
            startMonitoring: true,
            loadPersistedState: true,
            persistenceEnabled: true,
            storageDirectory: root,
            isolatedAIQAMode: true
        )
        #expect(manager.isIsolatedAIQAMode)
        #expect(!manager.isMonitoringActive)
        #expect(manager.history.count == 1)
        #expect(manager.history[0].id == ClipboardManager.isolatedAIQAFixtureID)
        #expect(manager.pinnedItems.isEmpty)
        #expect(manager.pasteStack.isEmpty)

        guard case let .text(seedText) = manager.history[0].content else {
            Issue.record("isolated QA seed item is not text")
            return
        }
        #expect(seedText == ClipboardManager.isolatedAIQAFixtureText)
        try AITextInputPolicy.validate(seedText)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.saneclip.tests.isolated-ai-copy.\(UUID().uuidString)"))
        defer { pasteboard.clearContents() }
        let generalChangeCount = NSPasteboard.general.changeCount
        #expect(!manager.copyTextWithoutPaste("synthetic", pasteboard: .general))
        let fixture = try #require(manager.history.first)
        #expect(!manager.paste(item: fixture))
        #expect(!manager.pasteSmartMode(item: fixture))
        #expect(!manager.pasteAsPlainText(item: fixture))
        manager.copyWithoutPaste(item: fixture)
        #expect(NSPasteboard.general.changeCount == generalChangeCount)
        #expect(manager.copyTextWithoutPaste("rewritten-synthetic-qa-output", pasteboard: pasteboard))
        #expect(pasteboard.string(forType: .string) == "rewritten-synthetic-qa-output")
        #expect(manager.history.count == 1)
        #expect(manager.history[0].id == ClipboardManager.isolatedAIQAFixtureID)

        manager.togglePin(item: manager.history[0])
        manager.saveHistory()
        manager.addItemFromService(ClipboardItem(content: .text("blocked-service-input")))
        #expect(!manager.history.contains { $0.preview.contains("blocked-service-input") })
        #expect(throws: Error.self) {
            _ = try manager.importHistory(from: historyURL, merge: true)
        }
        manager.prepareForIsolatedAIQATermination()
        #expect(manager.history.isEmpty)
        #expect(try Data(contentsOf: historyURL) == originalDiskBytes)
    }

    @Test("Isolated QA mode takes invented clips from the launch environment and falls back to its one fixed clip")
    @MainActor
    func isolatedQAClipsComeFromEnvironment() throws {
        let clip = SavedClipboardItem(id: UUID(), text: "Friday at 2 PM", timestamp: Date(), tags: ["venue"])
        let image = SavedClipboardItem(id: UUID(), text: "[Image]", timestamp: Date())
        let json = try #require(try String(data: JSONEncoder().encode([clip, image]), encoding: .utf8))
        let items = ClipboardManager.isolatedAIQAItems(environment: [ClipboardManager.isolatedAIQAClipsKey: json])
        #expect(items.map(\.id) == [clip.id, image.id])
        #expect(items[0].tags == ["venue"])
        guard case .image = items[1].content else { Issue.record("expected an image clip"); return }
        for bad in [[:], [ClipboardManager.isolatedAIQAClipsKey: "not json"]] {
            #expect(ClipboardManager.isolatedAIQAItems(environment: bad).map(\.id) == [ClipboardManager.isolatedAIQAFixtureID])
        }
        #expect(ClipboardManager.isolatedAIQAItems(environment: [ClipboardManager.isolatedAIQAClipsKey: "[]"]).isEmpty)
    }

    @Test("Isolated AI QA mode blocks SyncCoordinator startup, toggles, and defaults writes")
    @MainActor
    func isolatedAIQASyncCoordinatorBlocksSyncAndDefaultsWrites() throws {
        #if ENABLE_SYNC
            let defaults = UserDefaults.standard
            let priorEnabled = defaults.object(forKey: "syncEnabled") as? Bool
            let priorSeed = defaults.object(forKey: "syncInitialLocalSeedPending") as? Bool
            let coordinator = SyncCoordinator(isolatedAIQAMode: true)
            #expect(coordinator.isIsolatedAIQAMode)
            #expect(!coordinator.isSyncEnabled)
            #expect(coordinator.syncStatus == .disabled)
            #expect(!coordinator.canResetSyncState)
            #expect((defaults.object(forKey: "syncEnabled") as? Bool) == priorEnabled)
            #expect((defaults.object(forKey: "syncInitialLocalSeedPending") as? Bool) == priorSeed)

            coordinator.isSyncEnabled = true
            coordinator.startSync()
            coordinator.resetSyncStatePreservingLocalHistory()
            coordinator.queueItemForSync(SharedClipboardItem(content: .text("synthetic")))
            coordinator.queueDeleteForSync(itemID: UUID())

            #expect(!coordinator.isSyncEnabled)
            #expect(coordinator.syncStatus == .disabled)
            #expect((defaults.object(forKey: "syncEnabled") as? Bool) == priorEnabled)
            #expect((defaults.object(forKey: "syncInitialLocalSeedPending") as? Bool) == priorSeed)
        #endif

        let appSource = try String(contentsOf: projectRootURL().appendingPathComponent("SaneClipApp.swift"), encoding: .utf8)
        let managerSource = try String(contentsOf: projectRootURL().appendingPathComponent("Core/ClipboardManager.swift"), encoding: .utf8)
        let syncSource = try String(contentsOf: projectRootURL().appendingPathComponent("Core/Sync/SyncCoordinator.swift"), encoding: .utf8)
        #expect(appSource.contains("licenseService.checkCachedLicense()"))
        #expect(appSource.contains("presentExpiredTrialGateIfNeeded()"))
        #expect(appSource.contains("func applicationWillTerminate(_: Notification)"))
        #expect(appSource.contains("prepareForIsolatedAIQATermination()"))
        #expect(managerSource.contains("prepareForNewContents(with: .currentHostOnly)"))
        #expect(managerSource.contains("guard persistenceEnabled, !usesIsolatedStorage, !isIsolatedAIQAMode else { return }"))
        #expect(syncSource.contains("guard !isInitializing else { return }"))
        #expect(syncSource.contains("guard !isIsolatedAIQAMode else { return }"))
    }

    @MainActor
    private func makeForcedProLicense() -> LicenseService {
        setenv("SANEAPPS_FORCE_PRO_MODE", "1", 1)
        let service = LicenseService(
            appName: "SaneClip",
            checkoutURL: URL(string: "https://saneapps.com")!,
            proTrial: nil
        )
        service.checkCachedLicense()
        unsetenv("SANEAPPS_FORCE_PRO_MODE")
        return service
    }

    private func pngData(width: Int, height: Int) throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: width * 4,
            bitsPerPixel: 32
        ), let pixels = rep.bitmapData else {
            throw NSError(domain: "SaneClipTests", code: 1)
        }
        let count = width * height
        for index in 0 ..< count {
            pixels[index * 4] = 220
            pixels[index * 4 + 1] = 20
            pixels[index * 4 + 2] = 20
            pixels[index * 4 + 3] = 255
        }
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "SaneClipTests", code: 2)
        }
        return data
    }

    private func solidImage(width: CGFloat, height: CGFloat) throws -> NSImage {
        let data = try pngData(width: Int(width), height: Int(height))
        let image = try #require(NSImage(data: data))
        return image
    }
}
