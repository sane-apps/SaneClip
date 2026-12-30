#if ENABLE_SYNC

    import CloudKit
    import CryptoKit
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Maps SharedClipboardItem ↔ CKRecord with optional E2E encryption
    struct SyncDataModel: Sendable {
        static let recordType = "ClipboardItem"
        static let zoneName = "ClipboardItems"
        static let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)

        // MARK: - CKRecord Field Keys

        private enum Field {
            static let content = "content"
            static let contentType = "contentType"
            static let timestamp = "timestamp"
            static let clipModifiedAt = "clipModifiedAt"
            static let sourceAppBundleID = "sourceAppBundleID"
            static let sourceAppName = "sourceAppName"
            static let pasteCount = "pasteCount"
            static let deviceId = "deviceId"
            static let deviceName = "deviceName"
            static let encrypted = "encrypted"
        }

        // MARK: - Fit Images in a Record

        /// CloudKit refuses a record over 1 MB, not counting assets. This leaves room for the other fields.
        static let maxContentBytes = 950_000

        /// Every send rebuilds all waiting records, so keep each shrunk picture until the app needs the memory.
        nonisolated(unsafe) private static let fittedImages = NSCache<NSString, NSData>()

        /// The encoded content. A picture too big for a record is sent as a smaller copy.
        /// shortcut: other devices get the smaller copy, use CKAsset once the iPhone history file can hold full-size pictures.
        static func contentData(for item: SharedClipboardItem) throws -> Data {
            guard case let .imageData(original, _, _) = item.content else { return try JSONEncoder().encode(item.content) }
            let key = "\(item.id)-\(original.count)" as NSString
            if let cached = fittedImages.object(forKey: key) { return cached as Data }

            let full = try JSONEncoder().encode(item.content)
            guard full.count > maxContentBytes else { return full }
            guard let source = CGImageSourceCreateWithData(original as CFData, nil) else { return full }

            for maxSide in [2880, 2048, 1440, 1024, 512] {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxSide
                ]
                let output = NSMutableData()
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let destination = CGImageDestinationCreateWithData(
                          output, UTType.heic.identifier as CFString, 1, nil
                      )
                else { return full }
                CGImageDestinationAddImage(
                    destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary
                )
                guard CGImageDestinationFinalize(destination) else { return full }

                let fitted = try JSONEncoder().encode(
                    SharedClipboardContent.imageData(output as Data, width: image.width, height: image.height)
                )
                if fitted.count <= maxContentBytes {
                    fittedImages.setObject(fitted as NSData, forKey: key)
                    return fitted
                }
            }
            return full
        }

        static func contentSize(of record: CKRecord) -> Int {
            (record[Field.content] as? Data)?.count ?? 0
        }

        // MARK: - Encode to CKRecord

        /// Convert a SharedClipboardItem to a CKRecord for CloudKit upload.
        /// If encryption is enabled, the content field is encrypted with AES-GCM.
        static func encode(
            _ item: SharedClipboardItem,
            encrypt: Bool,
            serverFields: Data? = nil
        ) throws -> CKRecord {
            let recordID = CKRecord.ID(recordName: item.id.uuidString, zoneID: zoneID)
            let record = Self.record(fromSystemFields: serverFields)
                ?? CKRecord(recordType: recordType, recordID: recordID)

            // Encode content
            let contentData = try Self.contentData(for: item)
            if encrypt {
                let encryptedData = try HistoryEncryption.encrypt(contentData)
                record[Field.content] = encryptedData as NSData
                record[Field.encrypted] = 1 as NSNumber
            } else {
                record[Field.content] = contentData as NSData
                record[Field.encrypted] = 0 as NSNumber
            }

            // Content type hint (unencrypted, for server-side filtering)
            switch item.content {
            case .text: record[Field.contentType] = "text"
            case .imageData: record[Field.contentType] = "image"
            }

            record[Field.timestamp] = item.timestamp as NSDate
            record[Field.clipModifiedAt] = (item.modificationDate ?? item.timestamp) as NSDate
            record[Field.sourceAppBundleID] = item.sourceAppBundleID as NSString?
            record[Field.sourceAppName] = item.sourceAppName as NSString?
            record[Field.pasteCount] = item.pasteCount as NSNumber
            record[Field.deviceId] = item.deviceId as NSString
            record[Field.deviceName] = item.deviceName as NSString

            return record
        }

        // MARK: - Server Version

        /// The record's identity and change tag without its content, so sync does not hold every picture in memory.
        static func systemFields(of record: CKRecord) -> Data {
            let archiver = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: archiver)
            archiver.finishEncoding()
            return archiver.encodedData
        }

        private static func record(fromSystemFields data: Data?) -> CKRecord? {
            guard let data, let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
            unarchiver.requiresSecureCoding = true
            defer { unarchiver.finishDecoding() }
            return CKRecord(coder: unarchiver)
        }

        // MARK: - Decode from CKRecord

        /// Convert a CKRecord from CloudKit into a SharedClipboardItem.
        /// Decrypts content if the encrypted flag is set.
        static func decode(_ record: CKRecord) throws -> SharedClipboardItem {
            guard record.recordType == recordType else {
                throw SyncError.wrongRecordType(record.recordType)
            }

            guard let contentData = record[Field.content] as? Data else {
                throw SyncError.missingField(Field.content)
            }

            let isEncrypted = (record[Field.encrypted] as? Int) == 1

            let content: SharedClipboardContent
            if isEncrypted {
                let decryptedData = try HistoryEncryption.decrypt(contentData)
                content = try JSONDecoder().decode(SharedClipboardContent.self, from: decryptedData)
            } else {
                content = try JSONDecoder().decode(SharedClipboardContent.self, from: contentData)
            }

            guard let timestamp = record[Field.timestamp] as? Date else {
                throw SyncError.missingField(Field.timestamp)
            }

            guard let id = UUID(uuidString: record.recordID.recordName) else {
                throw SyncError.invalidRecordID(record.recordID.recordName)
            }

            return SharedClipboardItem(
                id: id,
                content: content,
                timestamp: timestamp,
                sourceAppBundleID: record[Field.sourceAppBundleID] as? String,
                sourceAppName: record[Field.sourceAppName] as? String,
                pasteCount: (record[Field.pasteCount] as? Int) ?? 0,
                deviceId: (record[Field.deviceId] as? String) ?? "",
                deviceName: (record[Field.deviceName] as? String) ?? "",
                modificationDate: record[Field.clipModifiedAt] as? Date
            )
        }

        // MARK: - Errors

        enum SyncError: Error, LocalizedError {
            case wrongRecordType(String)
            case missingField(String)
            case invalidRecordID(String)

            var errorDescription: String? {
                switch self {
                case let .wrongRecordType(type): "Unexpected record type: \(type)"
                case let .missingField(field): "Missing required field: \(field)"
                case let .invalidRecordID(id): "Invalid record ID: \(id)"
                }
            }
        }
    }

#endif
