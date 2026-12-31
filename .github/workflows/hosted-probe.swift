// Measures the hosted Mac only. It uses no SaneClip code.
import AppKit
import SwiftUI
import Vision

@MainActor func say(_ s: String) { print("PROBE \(s)"); fflush(stdout) }

@MainActor func sheet(_ label: String, origin: NSPoint, settle: Double) async {
    let panel = NSPanel(contentRect: NSRect(origin: origin, size: NSSize(width: 300, height: 360)),
                        styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.orderFront(nil)
    let sheet = NSWindow(contentViewController: NSHostingController(rootView: Color.clear.frame(minWidth: 300, minHeight: 420)))
    say("\(label) before sheet=\(sheet.frame) panel=\(panel.frame)")
    panel.beginSheet(sheet) { _ in }
    let start = Date()
    var last = ""
    while Date().timeIntervalSince(start) < settle {
        let now = "attached=\(panel.attachedSheet != nil) visible=\(sheet.isVisible) sheet=\(sheet.frame) panel=\(panel.frame)"
        if now != last { say("\(label) t=\(String(format: "%.3f", Date().timeIntervalSince(start))) \(now)"); last = now }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    say("\(label) end overhangs=\(sheet.frame.minY < panel.frame.minY)")
    panel.endSheet(sheet)
    panel.close()
}

@MainActor func picture(_ text: String) -> CGImage? {
    let host = NSHostingView(rootView: Text(text).font(.system(size: 22)).foregroundColor(.black).padding(30).background(Color.white))
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep.cgImage
}

@MainActor func read(_ label: String, _ image: CGImage, _ level: VNRequestTextRecognitionLevel, cpu: Bool) {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = level
    request.usesLanguageCorrection = false
    do {
        let devices = try request.supportedComputeStageDevices
        if cpu {
            for (stage, list) in devices {
                if let device = list.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                    request.setComputeDevice(device, for: stage)
                } else { say("\(label) stage \(stage.rawValue) has no cpu device") }
            }
        }
        let start = Date()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        say("\(label) stages=\(devices.map { "\($0.key.rawValue):\($0.value.count)" }) seconds=\(String(format: "%.2f", Date().timeIntervalSince(start))) read=\(lines)")
    } catch { say("\(label) error=\(error)") }
}

@main struct Probe {
    @MainActor static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        for screen in NSScreen.screens { say("screen frame=\(screen.frame) visible=\(screen.visibleFrame) scale=\(screen.backingScaleFactor)") }
        await sheet("same-as-test", origin: NSPoint(x: 600, y: 400), settle: 3)
        await sheet("lower-on-screen", origin: NSPoint(x: 300, y: 250), settle: 3)
        if let image = picture("Pay once, yours forever\nEvery feature included") {
            read("accurate-default", image, .accurate, cpu: false)
            read("accurate-cpu", image, .accurate, cpu: true)
            read("fast-default", image, .fast, cpu: false)
            read("fast-cpu", image, .fast, cpu: true)
        } else { say("no picture") }
        say("done")
    }
}
