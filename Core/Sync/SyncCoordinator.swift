#if ENABLE_SYNC

    import CloudKit
    import Foundation
    import os.log
    #if os(macOS)
        import Security
    #endif

    #if os(iOS)
        import UIKit
    #endif

    /// Main sync orchestrator. Implements CKSyncEngineDelegate to handle
    /// bidirectional sync between local clipboard history and iCloud.
    ///
    /// Active in any build that compiles with ENABLE_SYNC.
    /// For SaneClip today that includes direct-download Release builds and
    /// App Store builds, so CloudKit production schema must be ready before
    /// shipping either channel.
    @MainActor
    @Observable
    class SyncCoordinator: NSObject, CKSyncEngineDelegate {
        static let shared = SyncCoordinator()

        nonisolated static let isolatedAIQAFlag = "--saneclip-isolated-ai-qa"
        nonisolated static let noKeychainFlag = "--sane-no-keychain"

        nonisolated static func isIsolatedAIQAModeEnabled(
            arguments: [String] = ProcessInfo.processInfo.arguments
        ) -> Bool {
            #if os(macOS)
                arguments.contains(isolatedAIQAFlag) && arguments.contains(noKeychainFlag)
            #else
                false
            #endif
        }

        let isIsolatedAIQAMode: Bool
        @ObservationIgnored private var isInitializing = true

        // MARK: - Published State

        var isSyncEnabled: Bool = false {
            didSet {
                guard !isInitializing else { return }
                guard !isIsolatedAIQAMode else {
                    if isSyncEnabled {
                        isSyncEnabled = false
                    }
                    syncStatus = .disabled
                    return
                }
                UserDefaults.standard.set(isSyncEnabled, forKey: "syncEnabled")
                if isSyncEnabled {
                    startSync()
                } else {
                    stopSync()
                }
            }
        }

        var syncStatus: SyncStatus = .idle
        var lastSyncDate: Date?
        /// True only while `syncNow()` runs. `syncStatus` can stay on "Syncing..." after launch, for example offline.
        var isSyncingNow = false
        var connectedDevices: [String] = []

        #if os(iOS)
            /// On iOS, synced items received from other devices are stored here.
            /// The ClipboardHistoryViewModel observes this array.
            var syncedItems: [SharedClipboardItem] = []
            private(set) var uploadedItemIDs: Set<UUID> = []
        #endif

        enum SyncStatus: String {
            case idle = "Idle"
            case syncing = "Syncing..."
            case error = "Error"
            case disabled = "Disabled"
            case noAccount = "No iCloud Account"
            case unavailable = "Unavailable in This Build"
        }

        var localItemCount: Int {
            localSeedItems().count
        }

        var remoteItemCount: Int? {
            #if os(iOS)
                syncedItems.count
            #else
                nil
            #endif
        }

        var canResetSyncState: Bool {
            guard !isIsolatedAIQAMode else { return false }
            return Self.shouldOfferManualReset(
                isSyncEnabled: isSyncEnabled,
                lastSyncDate: lastSyncDate,
                connectedDeviceCount: connectedDevices.count,
                hasPersistedState: FileManager.default.fileExists(atPath: stateFileURL.path)
            )
        }

        // MARK: - Private State

        private var syncEngine: CKSyncEngine?
        private var container: CKContainer?
        private let logger = Logger(subsystem: "com.saneclip.app", category: "Sync")
        private var pendingRecordIDs: Set<CKRecord.ID> = []
        /// Queued clips that CloudKit refused, for example with iCloud storage full. They wait for the
        /// next sync by hand, saved clip or launch, so a full iCloud is not tried in a loop.
        private var heldRecordIDs: Set<CKRecord.ID> = []
        private var heldSince = Date.distantPast
        /// Queued pictures that could not be opened. Sync must not say it is finished while one is waiting.
        private var unavailableRecordIDs: Set<CKRecord.ID> = []
        /// iCloud's copies of clips that this device must overwrite after a conflict, kept until the upload is settled.
        private var conflictRecords: [CKRecord.ID: CKRecord] = [:]
        private var isInitialLocalSeedPending = false {
            didSet {
                guard !isInitializing, !isIsolatedAIQAMode else { return }
                UserDefaults.standard.set(isInitialLocalSeedPending, forKey: Self.initialLocalSeedPendingKey)
            }
        }
        private var awaitingInitialZoneBootstrap = false {
            didSet {
                // Survives a quit between turning sync on and the first upload.
                guard !isInitializing, !isIsolatedAIQAMode else { return }
                UserDefaults.standard.set(awaitingInitialZoneBootstrap, forKey: Self.awaitingFirstZoneKey)
            }
        }

        /// True from the moment sync starts for the first time until every local clip is uploaded.
        var isFirstUploadPending: Bool {
            syncEngine != nil && (awaitingInitialZoneBootstrap || isInitialLocalSeedPending)
        }

        /// Local clips not in iCloud yet.
        var pendingUploadItemIDs: Set<UUID> {
            guard syncEngine != nil else { return [] }
            return Set(pendingRecordIDs.compactMap { UUID(uuidString: $0.recordName) })
        }
        #if os(iOS)
            private var pendingIOSItemsByID: [UUID: SharedClipboardItem] = [:]
        #endif
        nonisolated private static let containerIdentifier = "iCloud.com.saneclip.app"
        nonisolated private static let initialLocalSeedPendingKey = "syncInitialLocalSeedPending"
        nonisolated private static let awaitingFirstZoneKey = "syncAwaitingFirstZone"
        nonisolated private static let uploadedItemIDsKey = "syncUploadedItemIDs"
        nonisolated private static let lastRunAppVersionKey = "syncLastRunAppVersion"
        nonisolated private static let staleIOSBootstrapResetVersion = "2.2.6"

        private let deviceId: String = {
            #if os(macOS)
                return Host.current().localizedName ?? "Mac"
            #else
                return UIDevice.current.name
            #endif
        }()

        private let deviceName: String = {
            #if os(macOS)
                return "Mac"
            #else
                return UIDevice.current.model
            #endif
        }()

        // MARK: - State Persistence

        private var stateFileURL: URL {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let appFolder = appSupport.appendingPathComponent("SaneClip", isDirectory: true)
            try? FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
            return appFolder.appendingPathComponent("sync_state.data")
        }

        private func loadStateSerialization() -> CKSyncEngine.State.Serialization? {
            guard !isIsolatedAIQAMode else { return nil }
            guard let data = try? Data(contentsOf: stateFileURL) else { return nil }
            return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
        }

        private func saveStateSerialization(_ serialization: CKSyncEngine.State.Serialization) {
            guard !isIsolatedAIQAMode else { return }
            do {
                let data = try JSONEncoder().encode(serialization)
                try data.write(to: stateFileURL, options: .atomic)
            } catch {
                logger.error("Failed to save sync state: \(error.localizedDescription)")
            }
        }

        private static var currentAppVersion: String {
            Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        }

        // MARK: - Lifecycle

        init(isolatedAIQAMode: Bool) {
            self.isIsolatedAIQAMode = isolatedAIQAMode
            let savedEnabled = isolatedAIQAMode ? false : UserDefaults.standard.bool(forKey: "syncEnabled")
            super.init()
            if isolatedAIQAMode {
                isSyncEnabled = false
                isInitialLocalSeedPending = false
                syncStatus = .disabled
                isInitializing = false
                return
            }
            isSyncEnabled = savedEnabled
            isInitialLocalSeedPending = UserDefaults.standard.bool(forKey: Self.initialLocalSeedPendingKey)
            awaitingInitialZoneBootstrap = UserDefaults.standard.bool(forKey: Self.awaitingFirstZoneKey)
            #if os(iOS)
                let storedUploads = UserDefaults.standard.stringArray(forKey: Self.uploadedItemIDsKey) ?? []
                uploadedItemIDs = Set(storedUploads.compactMap(UUID.init(uuidString:)))
            #endif
            isInitializing = false
            if savedEnabled, Self.hasCloudKitCapability {
                startSync()
            } else if savedEnabled {
                isSyncEnabled = false
                syncStatus = .unavailable
                logger.error("CloudKit sync unavailable: missing iCloud/CloudKit entitlement for this build")
            }
        }

        convenience override init() {
            #if os(macOS)
                self.init(isolatedAIQAMode: ClipPreferences.isIsolated)
            #else
                self.init(isolatedAIQAMode: Self.isIsolatedAIQAModeEnabled())
            #endif
        }

        func startSync() {
            guard !isIsolatedAIQAMode else {
                syncStatus = .disabled
                return
            }
            guard syncEngine == nil else { return }
            guard Self.hasCloudKitCapability else {
                syncStatus = .unavailable
                logger.error("CloudKit sync unavailable: missing iCloud/CloudKit entitlement for this build")
                isSyncEnabled = false
                return
            }

            if container == nil {
                container = CKContainer(identifier: Self.containerIdentifier)
            }
            guard let container else {
                syncStatus = .unavailable
                logger.error("CloudKit sync unavailable: container initialization failed")
                isSyncEnabled = false
                return
            }

            var previousState = loadStateSerialization()
            #if os(iOS)
                let lastRunAppVersion = UserDefaults.standard.string(forKey: Self.lastRunAppVersionKey)
                if Self.shouldResetStaleIOSBootstrapState(
                    previousStateExists: previousState != nil,
                    lastRunAppVersion: lastRunAppVersion,
                    currentAppVersion: Self.currentAppVersion
                ) {
                    try? FileManager.default.removeItem(at: stateFileURL)
                    previousState = nil
                    isInitialLocalSeedPending = false
                    pendingRecordIDs.removeAll()
                    pendingIOSItemsByID.removeAll()
                    logger.info(
                        "Reset stale iPhone sync state after upgrading from pre-\(Self.staleIOSBootstrapResetVersion, privacy: .public) bootstrap path"
                    )
                }
                UserDefaults.standard.set(Self.currentAppVersion, forKey: Self.lastRunAppVersionKey)
            #endif
            let configuration = CKSyncEngine.Configuration(
                database: container.privateCloudDatabase,
                stateSerialization: previousState,
                delegate: self
            )

            syncEngine = CKSyncEngine(configuration)
            syncStatus = .syncing

            // Ensure our custom zone exists
            let zoneChange = CKSyncEngine.PendingDatabaseChange.saveZone(
                CKRecordZone(zoneID: SyncDataModel.zoneID)
            )
            syncEngine?.state.add(pendingDatabaseChanges: [zoneChange])
            if let syncEngine {
                pendingRecordIDs = Self.pendingSaveRecordIDs(from: syncEngine.state.pendingRecordZoneChanges)
            } else {
                pendingRecordIDs.removeAll()
            }
            #if os(iOS)
                // CKSyncEngine remembers which clips are waiting, not what is in them.
                pendingIOSItemsByID = Self.restoredPendingItems(
                    pendingRecordNames: pendingRecordIDs.map(\.recordName),
                    local: IOSHistoryDataContainer.load().map(Self.savedItems) ?? []
                )
            #endif
            awaitingInitialZoneBootstrap = awaitingInitialZoneBootstrap || Self.shouldQueueInitialLocalSeedAfterZoneBootstrap(
                previousStateExists: previousState != nil,
                savedZoneCount: 1
            )
            if isInitialLocalSeedPending, pendingRecordIDs.isEmpty, previousState != nil {
                isInitialLocalSeedPending = false
            }

            logger.info("Sync engine started")
        }

        func stopSync(setStatusToDisabled: Bool = true) {
            syncEngine = nil
            pendingRecordIDs.removeAll()
            heldRecordIDs.removeAll()
            unavailableRecordIDs.removeAll()
            conflictRecords.removeAll()
            if setStatusToDisabled {
                syncStatus = .disabled
            }
            logger.info("Sync engine stopped")
        }

        private static var hasCloudKitCapability: Bool {
            #if os(iOS)
                return true
            #else
            guard let task = SecTaskCreateFromSelf(nil) else { return false }

            let containerIdentifiers = entitlementStrings(
                for: "com.apple.developer.icloud-container-identifiers",
                task: task
            )
            let services = entitlementStrings(
                for: "com.apple.developer.icloud-services",
                task: task
            )

            return containerIdentifiers.contains(containerIdentifier) && services.contains("CloudKit")
            #endif
        }

        #if os(macOS)
        private static func entitlementStrings(for key: String, task: SecTask) -> [String] {
            var error: Unmanaged<CFError>?
            guard let rawValue = SecTaskCopyValueForEntitlement(task, key as CFString, &error) else {
                return []
            }

            if let values = rawValue as? [String] {
                return values
            }
            if let value = rawValue as? String {
                return [value]
            }
            if let values = rawValue as? NSArray {
                return values.compactMap { $0 as? String }
            }
            return []
        }
        #endif

        nonisolated static func initialRecordNamesToSeed(
            historyIDs: [UUID],
            pendingRecordNames: Set<String>
        ) -> [String] {
            historyIDs.map(\.uuidString).filter { !pendingRecordNames.contains($0) }
        }

        nonisolated static func initialLocalSeedItems(
            items: [SharedClipboardItem],
            pendingRecordNames: Set<String>
        ) -> [SharedClipboardItem] {
            items.filter { !pendingRecordNames.contains($0.id.uuidString) }
        }

        nonisolated static func pendingSaveRecordIDs(
            from changes: [CKSyncEngine.PendingRecordZoneChange]
        ) -> Set<CKRecord.ID> {
            Set(changes.compactMap { change in
                guard case let .saveRecord(recordID) = change else { return nil }
                return recordID
            })
        }

        nonisolated static func restoredPendingItems(
            pendingRecordNames: [String],
            local: [SharedClipboardItem]
        ) -> [UUID: SharedClipboardItem] {
            let names = Set(pendingRecordNames)
            return Dictionary(
                local.filter { names.contains($0.id.uuidString) }.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }

        /// The phone keeps 50 recent clips, and pins of any age.
        nonisolated static func savedItems(in container: IOSHistoryDataContainer) -> [SharedClipboardItem] {
            var seen = Set<UUID>()
            return (container.recentItems + container.pinnedItems)
                .compactMap(SharedClipboardItem.init(storedItem:))
                .filter { seen.insert($0.id).inserted }
        }

        /// During the first upload, a clip still waiting on this device is kept.
        nonisolated static func shouldApplyRemoteDeletion(
            of recordID: CKRecord.ID,
            isInitialLocalSeedPending: Bool,
            waiting: Set<CKRecord.ID>
        ) -> Bool {
            !isInitialLocalSeedPending || !waiting.contains(recordID)
        }

        /// Applies remote adds and deletes to the phone's lists.
        /// An empty incoming list still removes deleted ids. A deleted id is not added back.
        nonisolated static func mergingRemoteItems(
            history: [SharedClipboardItem],
            pinned: [SharedClipboardItem],
            incoming: [SharedClipboardItem],
            deletedIDs: Set<UUID>
        ) -> (history: [SharedClipboardItem], pinned: [SharedClipboardItem], didChange: Bool) {
            var history = history
            var pinned = pinned
            var didChange = false

            if !deletedIDs.isEmpty {
                let historyCount = history.count
                let pinnedCount = pinned.count
                history.removeAll { deletedIDs.contains($0.id) }
                pinned.removeAll { deletedIDs.contains($0.id) }
                didChange = history.count != historyCount || pinned.count != pinnedCount
            }

            let existingIDs = Set(history.map(\.id))
            let newItems = incoming.filter { item in
                !existingIDs.contains(item.id) && !deletedIDs.contains(item.id)
            }
            if !newItems.isEmpty {
                history.append(contentsOf: newItems)
                history.sort { $0.timestamp > $1.timestamp }
                didChange = true
            }

            return (history, pinned, didChange)
        }

        /// Only clips marked at save time are uploaded later.
        /// An empty mark list must not send the phone's old history back to iCloud.
        nonisolated static func shouldQueuePendingUpload(
            itemID: UUID,
            pendingIDs: Set<UUID>,
            uploadedIDs: Set<UUID>
        ) -> Bool {
            pendingIDs.contains(itemID) && !uploadedIDs.contains(itemID)
        }

        nonisolated static func uploadedIDList(existing: [String], newID: String, limit: Int = 400) -> [String] {
            var stored = existing
            stored.removeAll { $0 == newID }
            stored.append(newID)
            let cappedLimit = max(1, limit)
            if stored.count > cappedLimit {
                stored.removeFirst(stored.count - cappedLimit)
            }
            return stored
        }

        nonisolated static func shouldResetSyncState(forDeletedZoneIDs zoneIDs: [CKRecordZone.ID]) -> Bool {
            zoneIDs.contains(SyncDataModel.zoneID)
        }

        nonisolated static func shouldQueueInitialLocalSeedAfterZoneBootstrap(
            previousStateExists: Bool,
            savedZoneCount: Int
        ) -> Bool {
            !previousStateExists && savedZoneCount > 0
        }

        nonisolated static func shouldResetStaleIOSBootstrapState(
            previousStateExists: Bool,
            lastRunAppVersion: String?,
            currentAppVersion: String
        ) -> Bool {
            guard previousStateExists else { return false }
            guard isVersion(currentAppVersion, atLeast: staleIOSBootstrapResetVersion) else { return false }

            guard let lastRunAppVersion else {
                return true
            }

            return !isVersion(lastRunAppVersion, atLeast: staleIOSBootstrapResetVersion)
        }

        nonisolated static func shouldOfferManualReset(
            isSyncEnabled: Bool,
            lastSyncDate: Date?,
            connectedDeviceCount: Int,
            hasPersistedState: Bool
        ) -> Bool {
            isSyncEnabled || lastSyncDate != nil || connectedDeviceCount > 0 || hasPersistedState
        }

        nonisolated static func shouldRestartSyncAfterManualReset(isSyncEnabled: Bool) -> Bool {
            isSyncEnabled
        }

        private nonisolated static func isVersion(_ version: String, atLeast minimumVersion: String) -> Bool {
            version.compare(minimumVersion, options: .numeric) != .orderedAscending
        }

        nonisolated static func postBootstrapSeedFollowUp(seededRecordCount: Int) -> PostBootstrapSeedFollowUp {
            seededRecordCount > 0 ? .waitForAutomaticSend : .none
        }

        private static var historyReadable: Bool {
            #if os(macOS)
                guard let manager = ClipboardManager.shared else { return false }
                return manager.unreadableHistory == nil
            #else
                return true
            #endif
        }

        #if os(macOS)
            func historyBecameReadable() {
                guard isSyncEnabled, let syncEngine else { return }
                if seedDeferredForHistory { queueInitialLocalSeedIfNeeded() }
                if !syncEngine.state.pendingRecordZoneChanges.isEmpty {
                    Task { await self.syncNow() }
                }
            }
        #endif

        private var seedDeferredForHistory = false
        /// Clips are waiting, but the last batch could send none of them.
        private var isUploadBlocked = false
        private var hasStuckUploads: Bool {
            Self.hasStuckUploads(
                queue: syncEngine?.state.pendingRecordZoneChanges ?? [], isBlocked: isUploadBlocked,
                held: heldRecordIDs.union(unavailableRecordIDs)
            )
        }

        /// Deleted on this device, and iCloud has not heard yet. Queueing a save now would cancel that deletion.
        nonisolated static func isDeletedHere(_ id: CKRecord.ID, queue: [CKSyncEngine.PendingRecordZoneChange]) -> Bool {
            queue.contains(.deleteRecord(id))
        }

        /// Another device saved this clip first. That is settled on the spot, so it is not a sync error.
        nonisolated static func isConflict(_ error: CKError) -> Bool {
            error.code == .serverRecordChanged && error.serverRecord != nil
        }

        /// Reads the engine's queue, which drops an upload once its clip is deleted.
        nonisolated static func hasStuckUploads(
            queue: [CKSyncEngine.PendingRecordZoneChange],
            isBlocked: Bool,
            held: Set<CKRecord.ID>
        ) -> Bool {
            queue.contains { change in
                guard case let .saveRecord(id) = change else { return false }
                return isBlocked || held.contains(id)
            }
        }

        @discardableResult
        private func queueInitialLocalSeedIfNeeded() -> Int {
            guard awaitingInitialZoneBootstrap,
                  let syncEngine else { return 0 }

            guard Self.historyReadable else {
                seedDeferredForHistory = true
                return 0
            }
            seedDeferredForHistory = false
            let pendingRecordNames = Set(
                Self.pendingSaveRecordIDs(from: syncEngine.state.pendingRecordZoneChanges).map(\.recordName)
            )
            let itemsToSeed = Self.initialLocalSeedItems(
                items: localSeedItems(),
                pendingRecordNames: pendingRecordNames
            )
            awaitingInitialZoneBootstrap = false
            guard !itemsToSeed.isEmpty else { return 0 }

            let recordIDs = Set(itemsToSeed.map { item in
                CKRecord.ID(recordName: item.id.uuidString, zoneID: SyncDataModel.zoneID)
            })
            let changes = recordIDs.map(CKSyncEngine.PendingRecordZoneChange.saveRecord)
            syncEngine.state.add(pendingRecordZoneChanges: changes)
            pendingRecordIDs.formUnion(recordIDs)
            #if os(iOS)
                for item in itemsToSeed {
                    pendingIOSItemsByID[item.id] = item
                }
            #endif
            isInitialLocalSeedPending = true
            logger.info("Queued \(itemsToSeed.count) existing history items for initial sync")
            return itemsToSeed.count
        }

        private func localSeedItems() -> [SharedClipboardItem] {
            #if os(macOS)
                guard let manager = ClipboardManager.shared else { return [] }
                return manager.history.compactMap { item in
                    guard let content = manager.sharedContent(for: item) else { return nil }
                    return SharedClipboardItem(
                        id: item.id,
                        content: content,
                        timestamp: item.timestamp,
                        sourceAppBundleID: item.sourceAppBundleID,
                        sourceAppName: item.sourceAppName,
                        pasteCount: item.pasteCount,
                        note: item.note,
                        deviceId: deviceId,
                        deviceName: deviceName
                    )
                }
            #else
                guard let container = IOSHistoryDataContainer.load() else { return [] }
                return Self.savedItems(in: container)
            #endif
        }

        /// The open iPhone app calls this every 8 seconds, so only a sync by hand sends refused clips again at once.
        func syncNow(byHand: Bool = true) async {
            guard !isIsolatedAIQAMode, isSyncEnabled, let syncEngine else { return }

            isSyncingNow = true
            defer { isSyncingNow = false }
            syncStatus = .syncing
            logger.info("Manual sync requested: pendingRecords=\(self.pendingRecordIDs.count)")

            do {
                // A clip that cannot be sent must not stop new clips from arriving.
                var sendError: Error?
                isUploadBlocked = false
                if byHand || Date().timeIntervalSince(heldSince) > 300 { releaseHeldUploads() }
                do { try await syncEngine.sendChanges() } catch { sendError = error }
                // Sync was turned off or reset during the upload.
                guard syncEngine === self.syncEngine else { return }
                try await syncEngine.fetchChanges()
                guard syncEngine === self.syncEngine else { return }
                if let sendError { throw sendError }
                if hasStuckUploads {
                    // For example, the Keychain is locked, so the clip could not be encrypted.
                    syncStatus = .error
                    logger.error("Manual sync left clips waiting on this device")
                    return
                }
                // With nothing new, no event arrives to end the "Syncing..." status.
                if syncStatus == .syncing {
                    lastSyncDate = Date()
                    syncStatus = .idle
                }
                logger.info("Manual sync cycle completed")
            } catch let error as CKError {
                guard syncEngine === self.syncEngine else { return }
                applySyncFailure(for: error, message: "Manual sync failed")
            } catch {
                guard syncEngine === self.syncEngine else { return }
                syncStatus = .error
                logger.error("Manual sync failed: \(error.localizedDescription)")
            }
        }

        private func releaseHeldUploads() {
            guard !heldRecordIDs.isEmpty, let syncEngine else { return }
            heldRecordIDs.removeAll()
            // The zone may be what was missing. The clips are still in the engine's queue.
            syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncDataModel.zoneID))])
        }

        func resetSyncStatePreservingLocalHistory() {
            guard !isIsolatedAIQAMode else { return }
            logger.info("Manual iCloud sync reset requested")

            try? FileManager.default.removeItem(at: stateFileURL)
            connectedDevices.removeAll()
            pendingRecordIDs.removeAll()
            awaitingInitialZoneBootstrap = false
            isInitialLocalSeedPending = false
            lastSyncDate = nil

            #if os(iOS)
                pendingIOSItemsByID.removeAll()
                syncedItems.removeAll()
            #endif

            let shouldRestart = Self.shouldRestartSyncAfterManualReset(isSyncEnabled: isSyncEnabled)
            stopSync(setStatusToDisabled: !shouldRestart)
            if shouldRestart {
                startSync()
            }
        }

        // MARK: - Queue Local Changes

        /// Called by ClipboardManager when a new item is captured or modified.
        func queueItemForSync(_ item: SharedClipboardItem) {
            guard !isIsolatedAIQAMode, let syncEngine, isSyncEnabled else { return }

            let recordID = CKRecord.ID(
                recordName: item.id.uuidString,
                zoneID: SyncDataModel.zoneID
            )
            pendingRecordIDs.insert(recordID)
            #if os(iOS)
                pendingIOSItemsByID[item.id] = item
            #endif

            syncEngine.state.add(pendingRecordZoneChanges: [
                .saveRecord(recordID)
            ])

            logger.debug("Queued item for sync: \(item.id)")
        }

        /// Queue a delete operation for a removed item.
        func queueDeleteForSync(itemID: UUID) {
            #if os(iOS)
                // Otherwise the next refresh merges the deleted clip back into History.
                syncedItems.removeAll { $0.id == itemID }
            #endif
            guard !isIsolatedAIQAMode, let syncEngine, isSyncEnabled else { return }

            let recordID = CKRecord.ID(
                recordName: itemID.uuidString,
                zoneID: SyncDataModel.zoneID
            )

            forgetUpload(of: itemID)
            syncEngine.state.add(pendingRecordZoneChanges: [
                .deleteRecord(recordID)
            ])

            logger.debug("Queued delete for sync: \(itemID)")
        }

        /// A deleted clip must not be uploaded again.
        private func forgetUpload(of itemID: UUID) {
            let recordID = CKRecord.ID(recordName: itemID.uuidString, zoneID: SyncDataModel.zoneID)
            syncEngine?.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            pendingRecordIDs.remove(recordID)
            conflictRecords[recordID] = nil
            heldRecordIDs.remove(recordID)
            #if os(iOS)
                pendingIOSItemsByID.removeValue(forKey: itemID)
            #endif
        }

        // MARK: - CKSyncEngineDelegate

        nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
            await MainActor.run {
                self.processEvent(event, syncEngine: syncEngine)
            }
        }

        nonisolated static func changesToSend(
            _ changes: [CKSyncEngine.PendingRecordZoneChange],
            held: Set<CKRecord.ID>
        ) -> [CKSyncEngine.PendingRecordZoneChange] {
            changes.filter { change in
                guard case let .saveRecord(id) = change else { return true }
                return !held.contains(id)
            }
        }

        static func prepareUploads(
            _ filtered: [CKSyncEngine.PendingRecordZoneChange],
            waiting: inout Set<CKRecord.ID>,
            seeding: inout Bool,
            historyReadable: Bool,
            build: (CKRecord.ID) throws -> CKRecord?,
            remove: ([CKSyncEngine.PendingRecordZoneChange]) -> Void,
            unavailable: ([CKRecord.ID]) -> Void = { _ in }
        ) -> ([CKSyncEngine.PendingRecordZoneChange], [CKRecord.ID: CKRecord], [CKRecord.ID]) {
            guard historyReadable else { return ([], [:], []) }
            var records: [CKRecord.ID: CKRecord] = [:]
            var missingRecordIDs: [CKRecord.ID] = []
            var unavailableRecordIDs: [CKRecord.ID] = []
            var builtBytes = 0
            building: for change in filtered {
                // The rest go in the next batch. Building them all here for every batch freezes the app.
                if builtBytes >= SyncDataModel.maxContentBytes { break }
                if case let .saveRecord(recordID) = change {
                    do {
                        if let record = try build(recordID) {
                            records[recordID] = record
                            builtBytes += SyncDataModel.contentSize(of: record)
                        } else {
                            missingRecordIDs.append(recordID)
                        }
                    } catch SyncDataModel.SyncError.pictureUnavailable {
                        // Stays in the engine's queue for a later launch. The other clips still go.
                        unavailableRecordIDs.append(recordID)
                    } catch {
                        // A temporary encryption failure is not a missing clip. Leave it queued.
                        // Every clip needs the same key, so trying the rest only wastes time.
                        break building
                    }
                }
            }
            if !missingRecordIDs.isEmpty {
                // Only confirmed missing saves can leave both queues.
                remove(missingRecordIDs.map { .saveRecord($0) })
            }
            unavailable(unavailableRecordIDs)
            if !missingRecordIDs.isEmpty || !unavailableRecordIDs.isEmpty {
                // One damaged picture must not hold the first upload open forever.
                waiting.subtract(missingRecordIDs + unavailableRecordIDs)
                if waiting.isEmpty { seeding = false }
            }
            let pending = filtered.filter { change in
                guard case let .saveRecord(id) = change else { return true }
                return records[id] != nil
            }
            return (pending, records, missingRecordIDs)
        }

        nonisolated func nextRecordZoneChangeBatch(
            _ context: CKSyncEngine.SendChangesContext,
            syncEngine: CKSyncEngine
        ) async -> CKSyncEngine.RecordZoneChangeBatch? {
            // Collect records on MainActor first, then build batch outside
            let (pending, recordsByID, missingRecordIDs) = await MainActor.run {
                let scope = context.options.scope
                let filtered = Self.changesToSend(
                    syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) },
                    held: self.heldRecordIDs
                )
                var seeding = self.isInitialLocalSeedPending
                let batch = Self.prepareUploads(
                    filtered, waiting: &self.pendingRecordIDs, seeding: &seeding,
                    // An engine that was stopped sends nothing more.
                    historyReadable: syncEngine === self.syncEngine && Self.historyReadable,
                    build: { id in
                        try self.buildRecordForID(id).map {
                            SyncConflictResolver.recordToUpload($0, serverCopy: self.conflictRecords[id])
                        }
                    },
                    remove: { syncEngine.state.remove(pendingRecordZoneChanges: $0) },
                    unavailable: { self.unavailableRecordIDs.formUnion($0) }
                )
                if seeding != self.isInitialLocalSeedPending { self.isInitialLocalSeedPending = seeding }
                if syncEngine === self.syncEngine {
                    self.unavailableRecordIDs.subtract(batch.1.keys)
                    self.isUploadBlocked = batch.0.isEmpty && filtered.count > batch.2.count
                    // Automatic syncs end here. A sync by hand sets its own result.
                    if self.isUploadBlocked, self.syncStatus == .idle { self.syncStatus = .error }
                }
                return batch
            }

            logger.info(
                "Preparing record batch: pendingChanges=\(pending.count) saveRecords=\(recordsByID.count) missingRecords=\(missingRecordIDs.count)"
            )
            if !missingRecordIDs.isEmpty {
                let names = missingRecordIDs.map(\.recordName).joined(separator: ",")
                logger.error("Missing local records for sync batch: \(names, privacy: .public)")
            }

            guard !pending.isEmpty else { return nil }
            return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
                recordsByID[recordID]
            }
        }

        // MARK: - Event Processing

        private func processEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) {
            // An engine stopped mid-sync still reports. It must not delete clips or save its old state.
            guard syncEngine === self.syncEngine else { return }
            switch event {
            case let .stateUpdate(stateUpdate):
                saveStateSerialization(stateUpdate.stateSerialization)

            case let .accountChange(accountChange):
                handleAccountChange(accountChange)

            case let .fetchedRecordZoneChanges(changes):
                handleFetchedChanges(changes)

            case let .sentRecordZoneChanges(sentChanges):
                handleSentChanges(sentChanges)

            case let .fetchedDatabaseChanges(dbChanges):
                handleFetchedDatabaseChanges(dbChanges)

            case let .sentDatabaseChanges(sentDB):
                handleSentDatabaseChanges(sentDB)

            case let .didFetchRecordZoneChanges(fetchResult):
                handleDidFetchRecordZoneChanges(fetchResult)

            case .didSendChanges:
                break

            case .willFetchChanges, .willFetchRecordZoneChanges,
                 .willSendChanges,
                 .didFetchChanges:
                break // Progress events we don't need to act on

            @unknown default:
                logger.warning("Unknown sync event: \(String(describing: event))")
            }
        }

        // MARK: - Handle Fetched Changes

        private func handleFetchedChanges(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) {
            let queue = syncEngine?.state.pendingRecordZoneChanges ?? []
            for modification in changes.modifications {
                if Self.isDeletedHere(modification.record.recordID, queue: queue) { continue }
                do {
                    let shared = try SyncDataModel.decode(modification.record)
                    // Don't re-import our own device's items
                    guard shared.deviceId != deviceId else { continue }

                    notifyNewSyncedItem(shared)
                    logger.debug("Received synced item from \(shared.deviceName): \(shared.id)")

                    // Track connected devices
                    if !shared.deviceName.isEmpty, !connectedDevices.contains(shared.deviceName) {
                        connectedDevices.append(shared.deviceName)
                    }
                } catch {
                    logger.error("Failed to decode synced record: \(error.localizedDescription)")
                }
            }

            for deletion in changes.deletions {
                guard Self.shouldApplyRemoteDeletion(
                    of: deletion.recordID, isInitialLocalSeedPending: isInitialLocalSeedPending, waiting: pendingRecordIDs
                ) else {
                    logger.warning("Kept a clip deleted elsewhere because its first upload is pending")
                    continue
                }
                if let itemID = UUID(uuidString: deletion.recordID.recordName) {
                    notifyDeletedSyncedItem(itemID)
                }
            }

            lastSyncDate = Date()
            syncStatus = hasStuckUploads ? .error : .idle
        }

        // MARK: - Handle Sent Changes

        private func handleSentChanges(_ sentChanges: CKSyncEngine.Event.SentRecordZoneChanges) {
            logger.info(
                "Sent record changes: saved=\(sentChanges.savedRecords.count) failedSaves=\(sentChanges.failedRecordSaves.count) failedDeletes=\(sentChanges.failedRecordDeletes.count)"
            )
            // Remove successful saves from pending
            for saved in sentChanges.savedRecords {
                pendingRecordIDs.remove(saved.recordID)
                conflictRecords[saved.recordID] = nil
                #if os(iOS)
                    if let savedID = UUID(uuidString: saved.recordID.recordName) {
                        pendingIOSItemsByID.removeValue(forKey: savedID)
                        rememberUploadedItemID(savedID)
                    }
                #endif
            }

            // Space or the zone is back, so try the refused clips again.
            if !sentChanges.savedRecords.isEmpty { releaseHeldUploads() }

            // Handle failures
            let queue = syncEngine?.state.pendingRecordZoneChanges ?? []
            let failedSaves = sentChanges.failedRecordSaves.filter { !Self.isDeletedHere($0.record.recordID, queue: queue) }
            var hasUnsettledConflict = false
            for failure in failedSaves {
                let error = failure.error
                if Self.isConflict(error), let serverRecord = error.serverRecord {
                    // Conflict — resolve it
                    if let clientRecord = try? buildRecordForID(failure.record.recordID) {
                        if let merged = SyncConflictResolver.resolve(
                            clientRecord: clientRecord,
                            serverRecord: serverRecord
                        ) {
                            // Re-queue the merged record
                            conflictRecords[merged.recordID] = merged
                            pendingRecordIDs.insert(merged.recordID)
                            syncEngine?.state.add(pendingRecordZoneChanges: [
                                .saveRecord(merged.recordID)
                            ])
                        }
                        // If nil, the server's copy stands, so this clip is in iCloud.
                        else {
                            pendingRecordIDs.remove(failure.record.recordID)
                            conflictRecords[failure.record.recordID] = nil
                            #if os(iOS)
                                if let itemID = UUID(uuidString: failure.record.recordID.recordName) {
                                    pendingIOSItemsByID.removeValue(forKey: itemID)
                                    rememberUploadedItemID(itemID)
                                }
                            #endif
                        }
                    } else {
                        // The clip can't be read right now. The next batch keeps it waiting, or drops it if it is gone.
                        syncEngine?.state.add(pendingRecordZoneChanges: [.saveRecord(failure.record.recordID)])
                        unavailableRecordIDs.insert(failure.record.recordID)
                        hasUnsettledConflict = true
                        syncStatus = .error
                    }
                } else {
                    if Self.isSentAgainLater(error.code) {
                        heldRecordIDs.insert(failure.record.recordID)
                        heldSince = Date()
                        syncEngine?.state.add(pendingRecordZoneChanges: [.saveRecord(failure.record.recordID)])
                    } else if !Self.isRetriedBySyncEngine(error.code) {
                        // It will not be sent again, so do not wait for it.
                        pendingRecordIDs.remove(failure.record.recordID)
                        conflictRecords[failure.record.recordID] = nil
                    }
                    applySyncFailure(for: error, message: "Failed to save record \(failure.record.recordID)")
                }
            }

            // iCloud never had this clip, so there is nothing left to delete.
            let failedDeletes = sentChanges.failedRecordDeletes.filter { $0.value.code != .unknownItem }
            for (recordID, error) in failedDeletes {
                applySyncFailure(for: error, message: "Failed to delete record \(recordID)")
            }

            if isInitialLocalSeedPending, pendingRecordIDs.isEmpty {
                isInitialLocalSeedPending = false
            }

            let hadFailures = hasUnsettledConflict || !failedDeletes.isEmpty
                || failedSaves.contains { !Self.isConflict($0.error) }
            guard !hadFailures else {
                if syncStatus == .syncing {
                    syncStatus = .error
                }
                return
            }

            lastSyncDate = Date()
            syncStatus = hasStuckUploads ? .error : .idle
        }

        private func buildRecordForID(_ recordID: CKRecord.ID) throws -> CKRecord? {
            #if os(macOS)
                guard let manager = ClipboardManager.shared,
                      let itemID = UUID(uuidString: recordID.recordName),
                      let item = manager.history.first(where: { $0.id == itemID })
                else {
                    return nil
                }
                guard let content = manager.sharedContent(for: item) else {
                    throw SyncDataModel.SyncError.pictureUnavailable
                }

                let shared = SharedClipboardItem(
                    id: item.id,
                    content: content,
                    timestamp: item.timestamp,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    pasteCount: item.pasteCount,
                    deviceId: deviceId,
                    deviceName: deviceName
                )

                return try SyncDataModel.encode(shared, encrypt: Self.shouldEncryptSyncedContent())
            #else
                guard let itemID = UUID(uuidString: recordID.recordName),
                      let item = pendingIOSItemsByID[itemID]
                else {
                    return nil
                }
                return try SyncDataModel.encode(item, encrypt: Self.shouldEncryptSyncedContent())
            #endif
        }

        nonisolated static let encryptHistoryKey = "encryptHistory"

        nonisolated static func shouldEncryptSyncedContent(
            defaults: UserDefaults = .standard
        ) -> Bool {
            defaults.bool(forKey: encryptHistoryKey)
        }

        // MARK: - Handle Database Changes

        private func handleFetchedDatabaseChanges(_ changes: CKSyncEngine.Event.FetchedDatabaseChanges) {
            guard !isIsolatedAIQAMode else { return }
            let deletedZoneIDs = changes.deletions.map(\.zoneID)
            if Self.shouldResetSyncState(forDeletedZoneIDs: deletedZoneIDs) {
                logger.warning("Primary sync zone deleted on server — resetting local sync state and re-seeding history")
                try? FileManager.default.removeItem(at: stateFileURL)
                connectedDevices.removeAll()
                pendingRecordIDs.removeAll()
                isInitialLocalSeedPending = false
                stopSync()
                startSync()
                return
            }

            for deletion in changes.deletions {
                logger.info("Zone deleted from server: \(deletion.zoneID.zoneName)")
            }
        }

        private func handleSentDatabaseChanges(_ changes: CKSyncEngine.Event.SentDatabaseChanges) {
            for saved in changes.savedZones {
                logger.info("Zone created on server: \(saved.zoneID.zoneName)")
            }
            for failure in changes.failedZoneSaves {
                applySyncFailure(for: failure.error, message: "Failed to create zone")
            }
            for (zoneID, error) in changes.failedZoneDeletes {
                applySyncFailure(for: error, message: "Failed to delete zone \(zoneID.zoneName)")
            }

            let hadFailures = !changes.failedZoneSaves.isEmpty || !changes.failedZoneDeletes.isEmpty
            guard !hadFailures else {
                if syncStatus == .syncing {
                    syncStatus = .error
                }
                return
            }
            let seededRecordCount = queueInitialLocalSeedIfNeeded()
            if Self.postBootstrapSeedFollowUp(seededRecordCount: seededRecordCount) == .waitForAutomaticSend {
                syncStatus = .syncing
                logger.info("Queued initial local seed and waiting for CKSyncEngine to send pending records automatically")
                return
            }
            if !changes.savedZones.isEmpty || !changes.deletedZoneIDs.isEmpty {
                lastSyncDate = Date()
                syncStatus = .idle
            }
        }

        private func handleDidFetchRecordZoneChanges(_ fetchResult: CKSyncEngine.Event.DidFetchRecordZoneChanges) {
            guard let error = fetchResult.error else { return }
            applySyncFailure(for: error, message: "Failed to fetch zone changes")
        }

        // MARK: - Account Changes

        private func handleAccountChange(_ change: CKSyncEngine.Event.AccountChange) {
            guard !isIsolatedAIQAMode else { return }
            switch change.changeType {
            case .signIn:
                logger.info("iCloud account signed in")
                syncStatus = .idle
            case .switchAccounts:
                logger.info("iCloud account switched — clearing sync state")
                // Clear local sync state for the old account
                try? FileManager.default.removeItem(at: stateFileURL)
                connectedDevices.removeAll()
                pendingRecordIDs.removeAll()
                isInitialLocalSeedPending = false
                stopSync()
                startSync()
            case .signOut:
                logger.info("iCloud account signed out")
                syncStatus = .noAccount
                pendingRecordIDs.removeAll()
                isInitialLocalSeedPending = false
                stopSync(setStatusToDisabled: false)
            @unknown default:
                break
            }
        }

        /// The app must queue these again itself. The clip is fine, but iCloud could not take it.
        nonisolated static func isSentAgainLater(_ code: CKError.Code) -> Bool {
            [.quotaExceeded, .zoneNotFound, .batchRequestFailed, .operationCancelled].contains(code)
        }

        /// CKSyncEngine sends these again by itself, according to its header file.
        nonisolated static func isRetriedBySyncEngine(_ code: CKError.Code) -> Bool {
            switch code {
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                 .notAuthenticated, .requestRateLimited, .accountTemporarilyUnavailable:
                true
            default:
                false
            }
        }

        nonisolated static func status(for errorCode: CKError.Code) -> SyncStatus {
            switch errorCode {
            case .notAuthenticated:
                return .noAccount
            default:
                return .error
            }
        }

        nonisolated static func failureDiagnostic(message: String, error: CKError) -> String {
            let nsError = error as NSError
            var diagnostic = "\(message): domain=\(nsError.domain) code=\(error.code.rawValue) status=\(status(for: error.code).rawValue)"
            if !nsError.userInfo.isEmpty {
                let details = nsError.userInfo
                    .map { key, value in
                        "\(key)=\(String(describing: value))"
                    }
                    .sorted()
                    .joined(separator: "; ")
                diagnostic += " userInfo={\(details)}"
            }
            return diagnostic
        }

        private func applySyncFailure(for error: CKError, message: String) {
            syncStatus = Self.status(for: error.code)
            logger.error("\(Self.failureDiagnostic(message: message, error: error), privacy: .public)")
        }

        // MARK: - Notifications to Local Data Layer

        private func notifyNewSyncedItem(_ item: SharedClipboardItem) {
            #if os(macOS)
                guard let manager = ClipboardManager.shared else { return }
                if !manager.history.contains(where: { $0.id == item.id }) {
                    let clipItem = ClipboardItem(
                        id: item.id,
                        content: item.macOSContent,
                        timestamp: item.timestamp,
                        sourceAppBundleID: item.sourceAppBundleID,
                        sourceAppName: item.sourceAppName,
                        pasteCount: item.pasteCount
                    )
                    manager.insertSyncedItem(clipItem)
                }
            #else
                // Another device uploaded it again after the deletion.
                PendingRemoteDeletions.remove([item.id])
                if !syncedItems.contains(where: { $0.id == item.id }) {
                    syncedItems.insert(item, at: 0)
                }
            #endif
        }

        private func notifyDeletedSyncedItem(_ itemID: UUID) {
            forgetUpload(of: itemID)
            #if os(macOS)
                guard let manager = ClipboardManager.shared else { return }
                if manager.history.contains(where: { $0.id == itemID }) {
                    manager.deleteSyncedItem(itemID)
                }
            #else
                syncedItems.removeAll { $0.id == itemID }
                PendingRemoteDeletions.add(itemID)
                uploadedItemIDs.remove(itemID)
                PendingSyncUploadIDs.clear(itemID)
            #endif
        }

        #if os(iOS)
            private func rememberUploadedItemID(_ itemID: UUID) {
                let existing = UserDefaults.standard.stringArray(forKey: Self.uploadedItemIDsKey) ?? []
                let stored = Self.uploadedIDList(existing: existing, newID: itemID.uuidString)
                UserDefaults.standard.set(stored, forKey: Self.uploadedItemIDsKey)
                uploadedItemIDs = Set(stored.compactMap(UUID.init(uuidString:)))
                PendingSyncUploadIDs.clear(itemID)
            }
        #endif

        enum PostBootstrapSeedFollowUp {
            case none
            case waitForAutomaticSend
        }
    }

#endif
