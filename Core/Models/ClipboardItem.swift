import AppKit
import CryptoKit
import SwiftUI

enum ClipboardContent {
    case text(String)
    case image(NSImage)
}

struct ClipboardItem: Identifiable {
    let id: UUID
    let content: ClipboardContent
    let timestamp: Date
    let sourceAppBundleID: String?
    let sourceAppName: String?
    var pasteCount: Int
    var title: String?
    var tags: [String]
    var collection: String
    var note: String?
    var ocrText: String?
    /// When the text was last edited. Titles, tags and notes stay on this Mac, so they do not change it.
    var modificationDate: Date?

    init(
        id: UUID = UUID(),
        content: ClipboardContent,
        timestamp: Date = Date(),
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        pasteCount: Int = 0,
        title: String? = nil,
        tags: [String] = [],
        collection: String = "Default",
        note: String? = nil,
        ocrText: String? = nil,
        modificationDate: Date? = nil
    ) {
        self.id = id
        self.content = content
        self.timestamp = timestamp
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.pasteCount = pasteCount
        self.title = title
        self.tags = tags
        self.collection = collection
        self.note = note
        self.ocrText = ocrText
        self.modificationDate = modificationDate
    }

    /// Get the app icon for the source app. Cached by bundle id (see
    /// `SourceAppIconCache`) so a scrolling history doesn't do two NSWorkspace
    /// lookups per visible row on every render frame.
    var sourceAppIcon: NSImage? {
        guard let bundleID = sourceAppBundleID else { return nil }
        return SourceAppIconCache.icon(forBundleID: bundleID)
    }

    var syncVersionDate: Date { modificationDate ?? timestamp }

    var contentHash: String {
        switch content {
        case let .text(string):
            "text:\(string.hashValue)"
        case let .image(image):
            // `Data.hashValue` covers only the size and the first 80 bytes, so two
            // same-size screenshots with a plain top corner looked identical.
            if let data = image.tiffRepresentation {
                "image:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            } else {
                "image:\(id.uuidString)"
            }
        }
    }

    /// The same content copied again: new ID, time and source, with the customer's
    /// own title, tags, collection, note and counts carried over from the old clip.
    func keepingDetails(of old: ClipboardItem) -> ClipboardItem {
        ClipboardItem(
            id: id,
            content: content,
            timestamp: timestamp,
            sourceAppBundleID: sourceAppBundleID,
            sourceAppName: sourceAppName,
            pasteCount: max(pasteCount, old.pasteCount),
            title: title ?? old.title,
            tags: tags.isEmpty ? old.tags : Array(Set(tags).union(old.tags)).sorted(),
            collection: collection == "Default" ? old.collection : collection,
            note: note ?? old.note,
            ocrText: ocrText ?? old.ocrText,
            modificationDate: nil
        )
    }

    var preview: String {
        switch content {
        case let .text(string):
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > 100 {
                return String(trimmed.prefix(100)) + "..."
            }
            return trimmed
        case .image:
            return "[Image]"
        }
    }

    var ocrPreview: String? {
        guard let ocrText else { return nil }
        let trimmed = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count > 100 {
            return String(trimmed.prefix(100)) + "..."
        }
        return trimmed
    }

    var searchableText: String {
        var parts: [String] = []
        switch content {
        case let .text(string):
            parts.append(string)
        case .image:
            parts.append("[Image]")
        }
        if let ocrText, !ocrText.isEmpty {
            parts.append(ocrText)
        }
        if let note, !note.isEmpty {
            parts.append(note)
        }
        if let title, !title.isEmpty {
            parts.append(title)
        }
        parts.append(contentsOf: tags)
        parts.append(collection)
        return parts.joined(separator: "\n")
    }

    func matchesSearch(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return searchableText.localizedCaseInsensitiveContains(trimmed)
    }

    var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        return preview
    }

    var stats: String {
        switch content {
        case let .text(string):
            let words = string.split { $0.isWhitespace || $0.isNewline }.count
            let chars = string.count
            let wordLabel = words == 1 ? "word" : "words"
            let charLabel = chars == 1 ? "char" : "chars"
            return "\(words) \(wordLabel) · \(chars) \(charLabel)"
        case let .image(image):
            let size = image.size
            let dimensions = "\(Int(size.width))×\(Int(size.height))"
            return ocrPreview == nil ? dimensions : "\(dimensions) · OCR"
        }
    }

    /// Simple heuristic to detect if content is code
    var isCode: Bool {
        guard case let .text(string) = content else { return false }
        let codeIndicators = [
            "func ", "var ", "let ", "import ", "class ", "struct ",
            "def ", "package ", "{", "}", ";", "=>", "return"
        ]
        let lines = string.components(separatedBy: .newlines)

        // If it's multi-line and contains indicators
        if lines.count > 1 {
            let matches = codeIndicators.filter { string.contains($0) }.count
            return matches >= 2
        }

        // Single line code often has specific chars
        return string.contains(";") || string.contains("{") || string.contains("()")
    }

    /// Detect if content is a URL
    var isURL: Bool {
        guard case let .text(string) = content else { return false }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("www.")
    }

    /// Strip tracking parameters from URL (utm_*, fbclid, gclid, etc.)
    static func stripTrackingParams(from urlString: String) -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only a bare link is cleaned. Text that starts with a link and goes on keeps every character.
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              var components = URLComponents(string: trimmed)
        else {
            return urlString
        }

        let trackingPrefixes = [
            "utm_", "fbclid", "gclid", "ref_", "mc_",
            "yclid", "msclkid", "_ga", "_gl", "igshid", "s_kwcid",
            "gbraid", "wbraid", "dclid", "twclid", "li_fat_id", "mkt_tok",
            "_hsenc", "_hsmi", "oly_anon_id", "vero_id", "__s", "spm",
            "at_medium", "at_campaign", "cmpid", "ncid", "scid", "trk_contact"
        ]

        // Percent-encoded items keep the link's own escapes, so a signed link such as
        // `sig=a%2Bb` is not rewritten to `sig=a+b`.
        let items = components.percentEncodedQueryItems ?? []
        let kept = items.filter { item in
            let name = (item.name.removingPercentEncoding ?? item.name).lowercased()
            return !trackingPrefixes.contains(where: { name.hasPrefix($0) })
        }
        guard kept.count != items.count else { return trimmed }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept

        return components.string ?? urlString
    }

    /// Convert to platform-agnostic SharedClipboardContent for sync
    var sharedContent: SharedClipboardContent {
        switch content {
        case let .text(string):
            return .text(string)
        case let .image(image):
            if let tiffData = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiffData),
               let pngData = bitmap.representation(using: .png, properties: [:]) {
                return .imageData(pngData, width: Int(image.size.width), height: Int(image.size.height))
            }
            return .text("[Image conversion failed]")
        }
    }

    /// Relative timestamp string with smart scaling
    var timeAgo: String {
        let seconds = max(0, Int(-timestamp.timeIntervalSinceNow))
        if seconds < 60 {
            return "\(seconds)s ago"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}
