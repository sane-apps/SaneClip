import AppKit
import Foundation

@MainActor
enum AppReviewService {
    private static let lastRequest = "saneclip.review.last_prompt_date"
    private static let lastVersion = "saneclip.review.app_version_last_prompted"
    private static let actions = "saneclip.review.positive_actions_count"
    private static let manualReview = "saneclip.review.has_ever_reviewed"
    private static let threshold = 5

    static func recordPositiveAction(defaults: UserDefaults) {
        let count = defaults.integer(forKey: actions)
        if count < threshold { defaults.set(count + 1, forKey: actions) }
    }

    static func requestIfEligible(
        defaults: UserDefaults,
        version: String,
        now: Date = Date(),
        request: () -> Void
    ) {
        guard !version.isEmpty,
              !defaults.bool(forKey: manualReview),
              defaults.integer(forKey: actions) >= threshold,
              defaults.string(forKey: lastVersion) != version else { return }
        if let last = defaults.object(forKey: lastRequest) as? Date,
           now.timeIntervalSince(last) < 60 * 86400 { return }

        defaults.set(now, forKey: lastRequest)
        defaults.set(version, forKey: lastVersion)
        defaults.set(0, forKey: actions)
        request()
    }

    static func openAppStoreReviewPage(
        defaults: UserDefaults = ClipPreferences.current,
        openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        guard let url = URL(string: "https://apps.apple.com/app/id6758898132?action=write-review"),
              openURL(url) else { return }
        defaults.set(true, forKey: manualReview)
    }
}
