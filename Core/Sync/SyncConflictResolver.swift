#if ENABLE_SYNC

    import CloudKit
    import Foundation
    import os.log

    /// Resolves sync conflicts using timestamp-based last-write-wins strategy
    struct SyncConflictResolver: Sendable {
        private static let logger = Logger(subsystem: "com.saneclip.app", category: "SyncConflict")

        /// Resolve a conflict between client and server records.
        /// Strategy: newest edit wins. Older records fall back to their copy time.
        /// If versions are equal, server wins. Returns the merged record ready for
        /// re-upload, or nil if server should win.
        static func resolve(
            clientRecord: CKRecord,
            serverRecord: CKRecord
        ) -> CKRecord? {
            let clientVersion = versionDate(clientRecord)
            let serverVersion = versionDate(serverRecord)

            if clientVersion > serverVersion {
                // Client wins — copy client fields onto server record (preserves server change tag)
                let merged = serverRecord
                for key in clientRecord.allKeys() {
                    merged[key] = clientRecord[key]
                }
                logger.info("Conflict resolved: client wins (client=\(clientVersion), server=\(serverVersion))")
                return merged
            } else {
                // Server wins (or tie) — accept server version, no re-upload needed
                logger.info("Conflict resolved: server wins (client=\(clientVersion), server=\(serverVersion))")
                return nil
            }
        }

        private static func versionDate(_ record: CKRecord) -> Date {
            (record["clipModifiedAt"] as? Date)
                ?? (record["timestamp"] as? Date)
                ?? .distantPast
        }
    }

#endif
