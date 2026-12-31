// Measures the hosted Mac only. It uses no SaneClip code.
import AppKit
import CoreML
import SwiftUI
import Vision

@MainActor func say(_ s: String) { print("PROBE \(s)"); fflush(stdout) }

@MainActor func picture(_ text: String, _ size: CGFloat) -> CGImage? {
    let host = NSHostingView(rootView: Text(text).font(.system(size: size)).foregroundColor(.black).padding(30).background(Color.white))
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep.cgImage
}

@MainActor func read(_ label: String, _ image: CGImage, _ level: VNRequestTextRecognitionLevel, revision: Int? = nil, cpu: Bool = false) {
    let request = VNRecognizeTextRequest()
    if let revision { request.revision = revision }
    request.recognitionLevel = level
    request.usesLanguageCorrection = false
    if cpu, let device = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
        request.setComputeDevice(device, for: .main)
        request.setComputeDevice(device, for: .postProcessing)
    }
    do {
        try VNImageRequestHandler(cgImage: image).perform([request])
        say("\(label) revision=\(request.revision) read=\((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })")
    } catch { say("\(label) revision=\(request.revision) perform error=\(error)") }
}

@MainActor func readNew(_ label: String, _ image: CGImage, cpu: Bool) async {
    var request = RecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    if cpu, let device = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
        request.setComputeDevice(device, for: .main)
    }
    do { say("\(label) read=\(try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string })") }
    catch { say("\(label) perform error=\(error)") }
}

@main struct Probe {
    @MainActor static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        for screen in NSScreen.screens { say("screen frame=\(screen.frame) visible=\(screen.visibleFrame) scale=\(screen.backingScaleFactor)") }
        say("devices \(MLComputeDevice.allComputeDevices)")
        let words = "Pay once, yours forever\nEvery feature included\nYou're all set"
        guard let big = picture(words, 22), let small = picture(words, 11) else { say("no picture"); return }
        for revision in VNRecognizeTextRequest.supportedRevisions {
            read("accurate-cpu", big, .accurate, revision: revision, cpu: true)
            read("accurate-default", big, .accurate, revision: revision)
        }
        await readNew("new-accurate-cpu", big, cpu: true)
        await readNew("new-accurate-default", big, cpu: false)
        read("fast-22pt", big, .fast)
        read("fast-11pt", small, .fast)
        say("done")
    }
}
