import Foundation

#if os(macOS)
    import AppKit
#endif

/// Platform-agnostic clipboard content for cross-platform sync
enum SharedClipboardContent: Codable, Sendable {
    case text(String)
    case imageData(Data, width: Int, height: Int)

    private enum CodingKeys: String, CodingKey {
        case type, text, imageData, width, height
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)

        switch type {
        case "text":
            let text = try container.decode(String.self, forKey: .text)
            self = .text(text)
        case "image":
            let data = try container.decode(Data.self, forKey: .imageData)
            let width = try container.decode(Int.self, forKey: .width)
            let height = try container.decode(Int.self, forKey: .height)
            self = .imageData(data, width: width, height: height)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown content type"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .text(string):
            try container.encode("text", forKey: .type)
            try container.encode(string, forKey: .text)
        case let .imageData(data, width, height):
            try container.encode("image", forKey: .type)
            try container.encode(data, forKey: .imageData)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
        }
    }
}

/// Platform-agnostic clipboard item for cross-platform sync and iOS display
struct SharedClipboardItem: Identifiable, Codable, Sendable {
    let id: UUID
    let content: SharedClipboardContent
    let timestamp: Date
    let sourceAppBundleID: String?
    let sourceAppName: String?
    var pasteCount: Int
    var note: String?
    let deviceId: String
    let deviceName: String
    /// When the text was last edited. Kept separate from `timestamp`, which is when it was copied.
    var modificationDate: Date?

    init(
        id: UUID = UUID(),
        content: SharedClipboardContent,
        timestamp: Date = Date(),
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        pasteCount: Int = 0,
        note: String? = nil,
        deviceId: String = "",
        deviceName: String = "",
        modificationDate: Date? = nil
    ) {
        self.id = id
        self.content = content
        self.timestamp = timestamp
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.pasteCount = pasteCount
        self.note = note
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.modificationDate = modificationDate
    }

    var syncVersionDate: Date { modificationDate ?? timestamp }

    /// Text preview for display
    var preview: String {
        switch content {
        case let .text(string):
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            let singleLine = trimmed.replacingOccurrences(
                of: "\\s+",
                with: " ",
                options: .regularExpression
            )
            if singleLine.count > 100 {
                return String(singleLine.prefix(100)) + "..."
            }
            return singleLine
        case .imageData:
            return "[Image]"
        }
    }

    /// Check if content is a URL
    var isURL: Bool {
        guard case let .text(string) = content else { return false }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(string.startIndex..., in: string)
        let matches = detector?.numberOfMatches(in: string, options: [], range: range) ?? 0
        return matches > 0 && string.trimmingCharacters(in: .whitespacesAndNewlines).count < 500
    }

    /// Check if content looks like code
    var isCode: Bool {
        guard case let .text(string) = content else { return false }
        let codeIndicators = [
            "func ", "class ", "struct ", "enum ", "import ",
            "def ", "return ", "if ", "for ", "while ",
            "const ", "let ", "var ", "function ", "=>",
            "{", "}", "();", "[]", "</>", "#!/"
        ]
        return codeIndicators.contains { string.contains($0) }
    }

    #if os(macOS)
        /// Convert to macOS-native ClipboardContent
        var macOSContent: ClipboardContent {
            switch content {
            case let .text(string):
                return .text(string)
            case let .imageData(data, _, _):
                if let image = NSImage(data: data) {
                    return .image(image)
                }
                return .text("[Image load failed]")
            }
        }
    #endif

    /// Relative time for display
    var relativeTime: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: timestamp, relativeTo: Date())
    }

    /// Full text content (untruncated) for detail views
    var fullText: String? {
        if case let .text(string) = content { return string }
        return nil
    }

    /// Accessibility description
    var accessibilityDescription: String {
        var parts: [String] = []
        switch content {
        case let .text(string):
            if isURL { parts.append("Link") } else if isCode { parts.append("Code snippet") } else { parts.append("Text") }
            parts.append(String(string.prefix(80)))
        case .imageData:
            parts.append("Image")
        }
        if let source = sourceAppName {
            parts.append("from \(source)")
        }
        parts.append(relativeTime)
        return parts.joined(separator: ", ")
    }
}

extension SharedClipboardItem {
    init?(storedItem: StoredClipboardItem) {
        let content: SharedClipboardContent
        switch storedItem.contentKind {
        case .text:
            guard let text = storedItem.text else { return nil }
            content = .text(text)
        case .image:
            guard let imageData = storedItem.imageData,
                  let width = storedItem.imageWidth,
                  let height = storedItem.imageHeight else {
                return nil
            }
            content = .imageData(imageData, width: width, height: height)
        }

        self.init(
            id: storedItem.id,
            content: content,
            timestamp: storedItem.timestamp,
            sourceAppBundleID: storedItem.sourceAppBundleID,
            sourceAppName: storedItem.sourceAppName,
            pasteCount: storedItem.pasteCount,
            note: storedItem.note,
            deviceId: storedItem.deviceId,
            deviceName: storedItem.deviceName,
            modificationDate: storedItem.modificationDate
        )
    }

    var storedItem: StoredClipboardItem {
        let kind: StoredClipboardItem.ContentKind
        let text: String?
        let imageData: Data?
        let imageWidth: Int?
        let imageHeight: Int?

        switch content {
        case let .text(string):
            kind = .text
            text = string
            imageData = nil
            imageWidth = nil
            imageHeight = nil
        case let .imageData(data, width, height):
            kind = .image
            text = nil
            imageData = data
            imageWidth = width
            imageHeight = height
        }

        return StoredClipboardItem(
            id: id,
            contentKind: kind,
            text: text,
            imageData: imageData,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            timestamp: timestamp,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            pasteCount: pasteCount,
            note: note,
            deviceId: deviceId,
            deviceName: deviceName,
            modificationDate: modificationDate
        )
    }
}
