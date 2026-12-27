import Foundation
import os.log
#if canImport(StoreKit)
    import StoreKit
#endif

/// Manages Pro entitlement verification including grandfathering for past paying users.
///
/// Users who purchased SaneClip before the free-download model transition are automatically
/// grandfathered into Pro status based on their original purchase date via AppTransaction.
@MainActor
public enum EntitlementService {
    private static let logger = Logger(subsystem: "com.saneclip.app", category: "Entitlement")

    // MARK: - Storage Keys

    private static let grandfatheredProKey = "saneclip.entitlement.grandfathered_pro"
    private static let grandfatherCheckDateKey = "saneclip.entitlement.grandfather_check_date"
    private static let originalPurchaseDateKey = "saneclip.entitlement.original_purchase_date"
    private static let originalAppVersionKey = "saneclip.entitlement.original_app_version"

    // MARK: - Grandfathering Configuration

    /// The date when the free-download model was introduced.
    /// Users who purchased before this date are grandfathered into Pro.
    /// Set to December 27, 2026 (the transition date).
    private static let freeDownloadTransitionDate: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 27
        components.hour = 0
        components.minute = 0
        components.second = 0
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components) ?? Date.distantPast
    }()

    /// The highest app version that was paid-upfront before the free model.
    /// Users whose originalAppVersion is at or below this are grandfathered.
    /// Version 2.3.30 was the last paid version.
    private static let lastPaidAppVersion = "2.3.30"

    // MARK: - Entitlement Checking

    /// Checks if the user is grandfathered into Pro based on their original purchase.
    ///
    /// This uses StoreKit 2's AppTransaction to verify the original app purchase.
    /// Users are grandfathered if:
    /// 1. They have a valid AppTransaction, AND
    /// 2. Their original purchase date is before the free-download transition, OR
    /// 3. Their original app version is at or below the last paid version
    public static var isGrandfatheredPro: Bool {
        UserDefaults.standard.bool(forKey: grandfatheredProKey)
    }

    /// The user's original purchase date, if available.
    public static var originalPurchaseDate: Date? {
        UserDefaults.standard.object(forKey: originalPurchaseDateKey) as? Date
    }

    /// The user's original app version, if available.
    public static var originalAppVersion: String? {
        UserDefaults.standard.string(forKey: originalAppVersionKey)
    }

    /// Verifies grandfathering status using AppTransaction.
    ///
    /// Call this on app launch (after a brief delay) to check if the user
    /// should be grandfathered. The result is cached for performance.
    public static func verifyGrandfatheringStatus() async {
        #if APP_STORE
            // Check if we've already verified recently (within 24 hours)
            if let lastCheck = UserDefaults.standard.object(forKey: grandfatherCheckDateKey) as? Date,
               Date().timeIntervalSince(lastCheck) < 86400,
               UserDefaults.standard.object(forKey: grandfatheredProKey) != nil
            {
                logger.debug("Grandfathering status already checked recently")
                return
            }

            do {
                let verificationResult = try await AppTransaction.shared
                switch verificationResult {
                case let .verified(appTransaction):
                    let purchaseDate = appTransaction.originalPurchaseDate
                    let appVersion = appTransaction.originalAppVersion

                    // Store the original purchase info
                    UserDefaults.standard.set(purchaseDate, forKey: originalPurchaseDateKey)
                    UserDefaults.standard.set(appVersion, forKey: originalAppVersionKey)
                    UserDefaults.standard.set(Date(), forKey: grandfatherCheckDateKey)

                    // Check grandfathering criteria
                    let isPurchasedBeforeTransition = purchaseDate < freeDownloadTransitionDate
                    let isOldVersion = compareVersions(appVersion, lastPaidAppVersion) <= 0

                    let isGrandfathered = isPurchasedBeforeTransition || isOldVersion

                    UserDefaults.standard.set(isGrandfathered, forKey: grandfatheredProKey)

                    if isGrandfathered {
                        logger.info("User grandfathered into Pro: purchaseDate=\(purchaseDate), version=\(appVersion)")
                    } else {
                        logger.info("User not grandfathered: purchaseDate=\(purchaseDate), version=\(appVersion)")
                    }

                case .unverified:
                    logger.warning("AppTransaction verification failed")
                    UserDefaults.standard.set(Date(), forKey: grandfatherCheckDateKey)
                    // Don't change grandfathered status on verification failure
                }
            } catch {
                logger.error("Failed to get AppTransaction: \(error.localizedDescription)")
                // Don't change grandfathered status on error
            }
        #else
            logger.debug("Grandfathering check skipped: not an App Store build")
        #endif
    }

    /// Compares two version strings.
    /// Returns negative if v1 < v2, zero if equal, positive if v1 > v2.
    private static func compareVersions(_ v1: String, _ v2: String) -> Int {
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

    // MARK: - Testing

    /// Resets all entitlement state. For testing only.
    public static func resetForTesting() {
        UserDefaults.standard.removeObject(forKey: grandfatheredProKey)
        UserDefaults.standard.removeObject(forKey: grandfatherCheckDateKey)
        UserDefaults.standard.removeObject(forKey: originalPurchaseDateKey)
        UserDefaults.standard.removeObject(forKey: originalAppVersionKey)
        logger.debug("Entitlement service state reset for testing")
    }

    /// Sets grandfathering status directly. For testing only.
    public static func setGrandfatheredForTesting(_ isGrandfathered: Bool, purchaseDate: Date? = nil, appVersion: String? = nil) {
        UserDefaults.standard.set(isGrandfathered, forKey: grandfatheredProKey)
        if let date = purchaseDate {
            UserDefaults.standard.set(date, forKey: originalPurchaseDateKey)
        }
        if let version = appVersion {
            UserDefaults.standard.set(version, forKey: originalAppVersionKey)
        }
        UserDefaults.standard.set(Date(), forKey: grandfatherCheckDateKey)
        logger.debug("Entitlement state set for testing: grandfathered=\(isGrandfathered)")
    }
}
