import AppKit
import Foundation
@testable import SaneClip
import SaneUI
import SwiftUI
import Testing
import Vision

/// Setapp review rejects onboarding that talks about paying, prices, trials, subscriptions,
/// "free" or the App Store. These tests mount SaneUI's real welcome view with SaneClip's own
/// feature lists and a Setapp licence, draw each of the 7 pages, read the drawn text back with
/// Vision, and fail on any of those words. The direct render must still show its own wording,
/// which proves the text reader works (an empty read would fail it).
@Suite("Setapp welcome pages show no pricing words", .serialized)
@MainActor
struct SetappWelcomeCopyTests {
    /// Lower-cased fragments a Setapp customer must never see in onboarding.
    static let bannedInSetapp = [
        "pay once", "payment", "price", "trial", "subscription", "free", "$", "app store",
        "buy", "purchase", "donat", "sponsor", "license key", "licence key", "one-time",
        "checkout", "upgrade"
    ]

    @Test("Direct and App Store feature lists keep their wording")
    func directAndAppStoreListsUnchanged() {
        let directBasic = SaneClipOnboardingCopy.basicFeatures(for: .direct).map(\.text)
        #expect(directBasic.contains("Free iPhone & iPad companion app with optional private iCloud sync"))
        #expect(directBasic.first == "Clipboard history — last 50 items")
        #expect(SaneClipOnboardingCopy.basicFeatures(for: .appStore).map(\.text) == directBasic)
        #expect(SaneClipOnboardingCopy.proFeatures(for: .direct).first?.text == "Enjoy 14 days of Pro")
        #expect(SaneClipOnboardingCopy.proFeatures(for: .appStore).first?.text == "Everything in Basic, plus:")
        #expect(SaneClipOnboardingCopy.proFeatures(for: .direct).count == 10)
    }

    @Test("Setapp feature lists carry no pricing words")
    func setappListsNeutral() {
        let texts = (SaneClipOnboardingCopy.basicFeatures(for: .setapp) + SaneClipOnboardingCopy.proFeatures(for: .setapp))
            .map(\.text)
        #expect(texts.contains("iPhone & iPad companion app with optional private iCloud sync"))
        #expect(!texts.contains { $0.contains("last 50") }, "Setapp unlocks everything; no Basic limit")
        #expect(Self.bannedHits(in: texts).isEmpty, "Setapp list hit: \(Self.bannedHits(in: texts))")
    }

    @Test("SaneClip's permission page copy carries no pricing words")
    func permissionCopyNeutral() throws {
        let source = try String(contentsOf: Self.repoRoot.appendingPathComponent("SaneClipApp.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "private func welcomePermissionConfig() -> WelcomeGatePermissionConfig {"))
        let end = try #require(source.range(of: "\n    }\n", range: start.upperBound ..< source.endIndex))
        let literals = Self.stringLiterals(in: String(source[start.upperBound ..< end.lowerBound]))
        #expect(literals.count > 10)
        #expect(Self.bannedHits(in: literals).isEmpty, "permission copy hit: \(Self.bannedHits(in: literals))")
    }

    @Test("Every Setapp welcome page renders without pricing, trial, subscription or App Store text")
    func setappPagesRenderNeutral() async {
        let service = LicenseService(
            appName: "SaneClip",
            purchaseBackend: .setapp,
            keychain: WelcomeCopyKeychain(),
            userDefaults: Self.isolatedDefaults()
        )
        service.checkCachedLicense()
        #expect(service.isPro)
        var all: [String] = []
        for page in 0 ..< 7 {
            let text = await Self.renderedText(channel: .setapp, service: service, page: page)
            print("SANECLIP_SETAPP_WELCOME page \(page + 1): \(text.joined(separator: " | "))")
            #expect(!text.isEmpty, "page \(page + 1) rendered no readable text")
            let hits = Self.bannedHits(in: text)
            #expect(hits.isEmpty, "Setapp page \(page + 1) shows: \(hits)")
            all += text
        }
        let joined = all.joined(separator: "\n").lowercased()
        #expect(joined.contains("every feature included"), "Setapp promise line missing: \(joined)")
        #expect(joined.contains("all set"), "Setapp final title missing: \(joined)")
    }

    @Test("Direct welcome render still shows its own wording (proves the reader works)")
    func directRenderKeepsWording() async throws {
        let service = try LicenseService(
            appName: "SaneClip",
            purchaseBackend: .direct(checkoutURL: #require(URL(string: "https://example.com/checkout"))),
            keychain: WelcomeCopyKeychain(),
            userDefaults: Self.isolatedDefaults()
        )
        let promise = await Self.renderedText(channel: .direct, service: service, page: 4).joined(separator: "\n")
        #expect(promise.contains("Pay once, yours forever"), "direct page 5 read: \(promise)")
    }

    // MARK: - Helpers

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Throwaway defaults so test licences never touch the test host's real preferences.
    static func isolatedDefaults() -> UserDefaults {
        let name = "SetappWelcomeCopyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static func bannedHits(in texts: [String]) -> [String] {
        texts.flatMap { text -> [String] in
            let lower = text.lowercased()
            return bannedInSetapp.filter { lower.contains($0) }.map { "\($0) ← \(text)" }
        }
    }

    static func stringLiterals(in source: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#) else { return [] }
        let range = NSRange(source.startIndex..., in: source)
        return regex.matches(in: source, range: range).compactMap { match in
            Range(match.range(at: 1), in: source).map { String(source[$0]) }
        }
    }

    /// Mounts the real view in a window, draws it to a bitmap and reads the drawn text with Vision.
    static func renderedText(channel: SaneClipOnboardingCopy.Channel, service: LicenseService, page: Int) async -> [String] {
        _ = NSApplication.shared
        let view = WelcomeGateView(
            appName: "SaneClip",
            appIcon: "list.clipboard.fill",
            freeFeatures: SaneClipOnboardingCopy.basicFeatures(for: channel),
            proFeatures: SaneClipOnboardingCopy.proFeatures(for: channel),
            licenseService: service,
            initialPage: page,
            autoDismissOnPro: false
        )
        let size = WelcomeGateLayoutPolicy.frameSize(appSlug: "saneclip")
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: size.width, height: size.height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.close()
        }

        var lines: [String] = []
        for _ in 0 ..< 8 {
            try? await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            lines = recognizedLines(in: host)
            if lines.count > 2 { break }
        }
        return lines
    }

    private static func recognizedLines(in view: NSView) -> [String] {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .map { $0.replacingOccurrences(of: "\u{2019}", with: "'") }
    }
}

private final class WelcomeCopyKeychain: KeychainServiceProtocol, @unchecked Sendable {
    private var strings: [String: String] = [:]
    private var bools: [String: Bool] = [:]
    func bool(forKey key: String) throws -> Bool? { bools[key] }
    func set(_ value: Bool, forKey key: String) throws { bools[key] = value }
    func string(forKey key: String) throws -> String? { strings[key] }
    func set(_ value: String, forKey key: String) throws { strings[key] = value }
    func delete(_ key: String) throws { strings[key] = nil; bools[key] = nil }
}
