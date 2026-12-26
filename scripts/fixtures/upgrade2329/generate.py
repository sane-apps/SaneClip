"""Run from SaneClip root under Mini heavy_run with an empty scratch target."""
import subprocess, sys
from pathlib import Path
root=Path(sys.argv[1]).resolve()
root.mkdir(exist_ok=False)
def old(name):
    return subprocess.check_output(["git","show","b0fcedae97e4a60e1976be67f8f19bd65697fae1:Core/"+name+".swift"],text=True)
def section(s,start,end):
    return s[s.index(start):s.index(end,s.index(start))]
manager=old("ClipboardManager")
swift="import AppKit\nimport OSLog\n"+old("Models/SavedClipboardItem")+old("Models/Snippet")+old("Security/HistoryEncryption")
swift+="""
enum KeychainHelper {
    enum Result { case found(Data), missing, interactionNotAllowed, failed }
    static let historyEncryptionKeyAccount = "history-encryption-key"
    static func loadResult(account: String) -> Result { .found(Data(0..<32)) }
    static func save(data: Data, account: String) -> Bool { fatalError() }
}
let suite = "test.saneclip.writer." + UUID().uuidString
let prefs = UserDefaults(suiteName:suite)!
defer { prefs.removePersistentDomain(forName:suite) }
class SettingsModel {
    static let shared = SettingsModel()
    var encryptHistory = false { didSet { prefs.set(encryptHistory,forKey:"encryptHistory") } }
"""
swift+=section(old("SettingsModel"),"    var openHistoryAtCursor: Bool","    var useFloatingHistoryWindow: Bool").replace("UserDefaults.standard","prefs").replace("AtCursor: Bool {","AtCursor: Bool = false {")
swift+=section(old("ClipboardRulesManager"),"    var autoTrimWhitespace: Bool","    var lowercaseURLs: Bool").replace("UserDefaults.standard","prefs")
swift+="""
}
struct ClipboardItem {
    enum Content { case text(String), image(NSImage) }
    let id: UUID, content: Content, timestamp: Date
    let sourceAppBundleID = "example.fixture", sourceAppName = "Fixture", pasteCount = 3
    let title: String, tags = ["One","Two"], collection = "Archive", note = "Saved note"
    let ocrText: String?
}
class Writer {
    let logger = Logger()
    let isIsolatedAIQAMode = false, persistenceEnabled = true, usesIsolatedStorage = false, isolated = false
    var history = [ClipboardItem](), pinnedItems = [ClipboardItem]()
    let appStorageDirectory: URL
    init(_ url: URL) { appStorageDirectory = url }
    func demoteInMemoryImagesToThumbnails() {}
    func updateWidgetData() {}
    var snippetsFileURL: URL { appStorageDirectory.appendingPathComponent("snippets.json") }
    let snippets = [Snippet(name:"Greeting",template:"Hello {{name}}",shortcut:";hello",category:"Work",useCount:4)]
"""
swift+=section(manager,"    private var historyFileURL:","    /// Delete the thumbnail file")
swift+=section(manager,"    private func originalImageFilename","    /// Prefer on-disk original PNG")
swift+=section(manager,"    func saveHistory()","    // MARK: - Widget Support").replace("UserDefaults.standard","prefs")
swift+=section(old("SnippetManager"),"    private func saveSnippets()","    private func loadSnippets()").replace("private func saveSnippets","func saveSnippets")
swift+="""
}
let image = NSImage(size:NSSize(width:320,height:240))
image.lockFocus()
NSColor.blue.setFill()
NSRect(x:0,y:0,width:320,height:240).fill()
image.unlockFocus()
for encrypted in [false,true] {
    let folder = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(encrypted ? "sealed":"plain")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
    let writer = Writer(folder)
    SettingsModel.shared.encryptHistory = encrypted
    SettingsModel.shared.openHistoryAtCursor = true
    SettingsModel.shared.autoTrimWhitespace = true
    for i in 0..<75 {
        let picture = i == 5 || i == 71
        writer.history.append(ClipboardItem(id:UUID(),content:picture ? .image(image):.text("Item "+String(i)),timestamp:Date(timeIntervalSince1970:1780000000-Double(i)),title:"Title "+String(i),ocrText:picture ? "Picture":nil))
    }
    writer.pinnedItems = [71,6,0].map { writer.history[$0] }
    writer.saveHistory()
    writer.saveSnippets()
    try JSONSerialization.data(withJSONObject:prefs.persistentDomain(forName:suite)!,options:.sortedKeys).write(to:folder.appendingPathComponent("prefs.json"))
}
"""
(root/"main.swift").write_text(swift)
subprocess.run(["xcrun","swiftc",str(root/"main.swift"),"-o",str(root/"writer")],check=True)
subprocess.run([str(root/"writer"),str(root)],check=True)
