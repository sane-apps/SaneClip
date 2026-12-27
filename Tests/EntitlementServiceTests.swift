import Foundation
import Testing
@testable import SaneClip

@Suite("Entitlement Service", .serialized)
@MainActor
struct EntitlementServiceTests {

    // MARK: - Version Comparison Tests

    @Test("Version comparison handles equal versions")
    func versionComparisonEqual() {
        #expect(compareVersions("2.3.30", "2.3.30") == 0)
        #expect(compareVersions("1.0.0", "1.0.0") == 0)
        #expect(compareVersions("0.0.1", "0.0.1") == 0)
    }

    @Test("Version comparison handles less than")
    func versionComparisonLessThan() {
        #expect(compareVersions("2.3.29", "2.3.30") < 0)
        #expect(compareVersions("2.2.30", "2.3.30") < 0)
        #expect(compareVersions("1.3.30", "2.3.30") < 0)
        #expect(compareVersions("2.3", "2.3.30") < 0)
    }

    @Test("Version comparison handles greater than")
    func versionComparisonGreaterThan() {
        #expect(compareVersions("2.3.31", "2.3.30") > 0)
        #expect(compareVersions("2.4.0", "2.3.30") > 0)
        #expect(compareVersions("3.0.0", "2.3.30") > 0)
        #expect(compareVersions("2.3.30.1", "2.3.30") > 0)
    }

    @Test("Version comparison handles different component counts")
    func versionComparisonDifferentComponents() {
        #expect(compareVersions("2.3", "2.3.0") == 0)
        #expect(compareVersions("2", "2.0.0") == 0)
        #expect(compareVersions("2.3.30", "2.3.30.0") == 0)
    }

    // MARK: - Grandfathering Logic Tests

    @Test("Grandfathering defaults to false")
    func grandfatheringDefaultsFalse() {
        EntitlementService.resetForTesting()
        #expect(!EntitlementService.isGrandfatheredPro)
    }

    @Test("Grandfathering can be set for testing")
    func grandfatheringCanBeSet() {
        EntitlementService.resetForTesting()

        EntitlementService.setGrandfatheredForTesting(true)
        #expect(EntitlementService.isGrandfatheredPro)

        EntitlementService.setGrandfatheredForTesting(false)
        #expect(!EntitlementService.isGrandfatheredPro)

        EntitlementService.resetForTesting()
    }

    @Test("Grandfathering stores purchase date")
    func grandfatheringStoresPurchaseDate() {
        EntitlementService.resetForTesting()

        let testDate = Date(timeIntervalSince1970: 1700000000)
        EntitlementService.setGrandfatheredForTesting(true, purchaseDate: testDate)

        #expect(EntitlementService.originalPurchaseDate == testDate)

        EntitlementService.resetForTesting()
    }

    @Test("Grandfathering stores app version")
    func grandfatheringStoresAppVersion() {
        EntitlementService.resetForTesting()

        EntitlementService.setGrandfatheredForTesting(true, appVersion: "2.3.29")

        #expect(EntitlementService.originalAppVersion == "2.3.29")

        EntitlementService.resetForTesting()
    }

    @Test("Reset clears all entitlement data")
    func resetClearsAllData() {
        EntitlementService.setGrandfatheredForTesting(
            true,
            purchaseDate: Date(),
            appVersion: "2.3.30"
        )

        EntitlementService.resetForTesting()

        #expect(!EntitlementService.isGrandfatheredPro)
        #expect(EntitlementService.originalPurchaseDate == nil)
        #expect(EntitlementService.originalAppVersion == nil)
    }

    // MARK: - Helper

    private func compareVersions(_ v1: String, _ v2: String) -> Int {
        let components1 = v1.split(separator: ".").compactMap { Int($0) }
        let components2 = v2.split(separator: ".").compactMap { Int($0) }

        let maxLength = max(components1.count, components2.count)

        for i in 0 ..< maxLength {
            let c1 = i < components1.count ? components1[i] : 0
            let c2 = i < components2.count ? components2[i] : 0

            if c1 < c2 { return -1 }
            if c1 > c2 { return 1 }
        }

        return 0
    }
}
