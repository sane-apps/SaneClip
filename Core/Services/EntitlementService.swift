import Foundation
import SaneUI

@MainActor
enum EntitlementService {
    /// Basic was already a free download. Its app receipt alone cannot prove a Pro purchase.
    static func appStore(keychain: KeychainServiceProtocol, defaults: UserDefaults) -> LicenseService {
        LicenseService(
            appName: "SaneClip",
            purchaseBackend: .appStore(productID: "com.saneclip.app.pro.unlock"),
            keychain: keychain,
            userDefaults: defaults
        )
    }
}
