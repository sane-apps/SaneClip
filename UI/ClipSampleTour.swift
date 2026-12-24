import AppKit
import SaneUI
import SwiftUI

/// Sample data never enters history, sync, the system clipboard or analytics.
struct ClipSample {
    enum Step: Int, CaseIterable {
        case history, tools, privacy
    }

    enum Entry: String, CaseIterable {
        case time = "Friday at 2 PM"
        case address = "14 Maple Street"
        case room = "Room 204"

        var icon: String {
            switch self {
            case .time: "calendar"
            case .address: "mappin.and.ellipse"
            case .room: "door.left.hand.open"
            }
        }
    }

    private(set) var step = Step.history
    var recovered: Entry?
    var reply: String? {
        recovered.map { "Thanks for the details! I’ve saved “\($0.rawValue)” for our visit." }
    }

    mutating func next() {
        switch step {
        case .history:
            if recovered != nil { step = .tools }
        case .tools:
            step = .privacy
        case .privacy:
            break
        }
    }

    mutating func back() {
        step = step == .privacy ? .tools : .history
    }
}

@MainActor
final class ClipSampleTour: NSObject, NSWindowDelegate {
    private static var active: ClipSampleTour?
    private var window: NSWindow?
    private var completion: (() -> Void)?

    static func show(firstRun: Bool = false, completion: (() -> Void)? = nil) {
        // A replay requested while the first window is opening must not
        // swallow the callback that continues setup.
        let controller = active ?? ClipSampleTour()
        active = controller
        if firstRun { controller.completion = completion }
        if controller.window == nil || firstRun {
            let view = ClipSampleTourView(firstRun: firstRun) { [weak controller] in
                controller?.window?.performClose(nil)
            }
            let window = controller.window ?? NSWindow()
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "Try SaneClip")
            window.contentViewController = NSHostingController(rootView: view)
            window.appearance = NSAppearance(named: .darkAqua)
            window.setContentSize(NSSize(width: 640, height: 480))
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = controller
            controller.window = window
        }
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_: Notification) {
        let finish = completion
        completion = nil
        window = nil
        Self.active = nil
        finish?()
    }
}

/// Keeps every icon in the same column, so the words beside them line up.
private struct TourRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
    }
}

private struct ClipSampleTourView: View {
    let firstRun: Bool
    let finish: () -> Void
    @State private var sample = ClipSample()
    @State private var showingReply = false
    @State private var readingImage = false
    @State private var recognizedText: String?
    @State private var failedOCR = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label("SaneClip", systemImage: "list.clipboard.fill")
                    .foregroundStyle(Color.saneAccent)
                    .font(.headline)
                Spacer()
                Text("Step \(sample.step.rawValue + 1) of \(ClipSample.Step.allCases.count)")
            }
            Group {
                switch sample.step {
                case .history: history
                case .tools: tools
                case .privacy: privacy
                }
            }
            Spacer(minLength: 0)
            HStack {
                if sample.step != .history {
                    Button("Back") { sample.back() }
                        .buttonStyle(ClipActionButtonStyle())
                }
                Spacer()
                if sample.step != .privacy {
                    Button("Skip tour", action: finish)
                        .buttonStyle(ClipActionButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
                Button(nextTitle) {
                    if sample.step == .privacy { finish() } else { sample.next() }
                }
                .buttonStyle(ClipActionButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(sample.step == .history && sample.recovered == nil)
            }
        }
        .font(.system(size: 15))
        .foregroundStyle(.white)
        .padding(30)
        .frame(width: 640, height: 480)
        .background(LinearGradient(colors: [Color.saneAccent.opacity(0.13), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
        .task(id: readingImage) {
            guard readingImage else { return }
            await readSampleImage()
        }
    }

    private var nextTitle: LocalizedStringKey {
        switch sample.step {
        case .history: "Try Pro tools"
        case .tools: "Privacy controls"
        case .privacy: firstRun ? "Continue setup" : "Done"
        }
    }

    @ViewBuilder private var history: some View {
        heading("Get back an earlier copy", "You copied the time last. Choose a sample clip to bring it back.")
        VStack(spacing: 6) {
            ForEach(ClipSample.Entry.allCases, id: \.self) { entry in
                Button {
                    sample.recovered = entry
                    showingReply = false
                } label: {
                    HStack {
                        Label(entry.rawValue, systemImage: entry.icon)
                            .labelStyle(TourRowLabelStyle())
                        Spacer()
                        if sample.recovered == entry {
                            Label("Recovered", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Color.saneAccent)
                        } else {
                            Image(systemName: "arrow.uturn.backward")
                        }
                    }
                    .padding(12)
                    .background(.white.opacity(sample.recovered == entry ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sample.recovered == entry ? .isSelected : [])
            }
        }
        Label("These samples leave your clipboard alone. New copies can still enter history.", systemImage: "lock.shield")
            .font(.system(size: 14))
    }

    @ViewBuilder private var tools: some View {
        heading("Use the same reply again", "With Pro, fill in a saved reply or pull text from an image. Try either here.")
        VStack(alignment: .leading, spacing: 12) {
            Button("Fill in saved reply") { showingReply = true }
                .buttonStyle(ClipActionButtonStyle())
            Text(showingReply ? sample.reply ?? "" : "Thanks for the details! I’ve saved “{{detail}}” for our visit.")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 16) {
                sampleImage
                Button(readingImage ? "Reading image…" : "Extract text") { readingImage = true }
                    .buttonStyle(ClipActionButtonStyle())
                    .disabled(readingImage)
            }
            if let recognizedText {
                Label(recognizedText, systemImage: "text.viewfinder")
            } else if failedOCR {
                Text("Couldn’t read this image. Try again or continue to privacy controls.")
            } else {
                Text("Text recognition happens on your Mac.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private var sampleImage: some View {
        Text("Visitor entrance")
            .font(.system(size: 20, weight: .bold, design: .rounded))
            .foregroundStyle(.black)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
    }

    @MainActor private func readSampleImage() async {
        defer { readingImage = false }
        failedOCR = false
        recognizedText = nil
        let renderer = ImageRenderer(content: sampleImage)
        renderer.scale = 3
        guard let image = renderer.cgImage,
              let text = try? await CaptureOCRService().recognizeText(in: image, language: .englishUS, quickPreview: true),
              !text.isEmpty else {
            failedOCR = true
            return
        }
        recognizedText = text
    }

    @ViewBuilder private var privacy: some View {
        heading("Choose what stays private", "Open history from the menu bar or press ⌃⇧⌘Y by default.")
        VStack(alignment: .leading, spacing: 16) {
            Label("Exclude apps whose copies you want to keep out of history.", systemImage: "hand.raised")
            Label("Password detection can miss passwords. Exclude sensitive apps.", systemImage: "key")
            Label("Pro adds Touch ID and encryption for saved history.", systemImage: "lock.shield")
        }
        .labelStyle(TourRowLabelStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        Button("Open privacy settings") { SettingsWindowController.open(tab: .privacy) }
            .buttonStyle(ClipActionButtonStyle())
    }

    private func heading(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 30, weight: .bold, design: .serif))
            Text(detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}
