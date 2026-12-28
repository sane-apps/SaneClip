import Foundation
@testable import SaneClip
import SaneUI
import StoreKitTest
import Testing

@MainActor
struct EntitlementServiceTests {
    @Test("An existing Pro purchase survives launch, Restore and relaunch. A free download alone stays Basic")
    func existingPurchase() async throws {
        let configuration = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("SaneClip/SaneClipProducts.storekit")
        let session = try SKTestSession(contentsOf: configuration)
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let suite = "tests.saneclip.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "saneclip.entitlement.grandfathered_pro")
        func launch() async throws -> LicenseService {
            let service = EntitlementService.appStore(keychain: EmptyKeychain(), defaults: defaults)
            service.checkCachedLicense()
            for _ in 0 ..< 200 {
                if service.hasCompletedPurchaseStateRefresh { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(service.hasCompletedPurchaseStateRefresh)
            return service
        }

        let running = try await launch()
        #expect(!running.isPro)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 0, isPro: running.isPro) == 50)
        _ = try await session.buyProduct(identifier: "com.saneclip.app.pro.unlock")
        for _ in 0 ..< 200 {
            if running.isPro { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(running.isPro)
        let upgraded = try await launch()
        #expect(upgraded.isPro)
        await upgraded.restorePurchases()
        #expect(upgraded.purchaseError == nil)
        #expect(upgraded.isPro)
        #expect(ClipboardManager.historyLimit(maxHistorySize: 0, isPro: upgraded.isPro) == Int.max)
    }

    private struct EmptyKeychain: KeychainServiceProtocol {
        func bool(forKey _: String) throws -> Bool? { nil }
        func string(forKey _: String) throws -> String? { nil }
        func set(_: Bool, forKey _: String) throws {}
        func set(_: String, forKey _: String) throws {}
        func delete(_: String) throws {}
    }
}
