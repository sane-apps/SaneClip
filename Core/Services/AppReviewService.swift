import Foundation
import os.log
#if canImport(StoreKit)
    import StoreKit
#endif

/// Manages App Store review prompts with rate limiting and positive-moment detection.
///
/// StoreKit's `requestReview()` is rate-limited by the system (Apple shows a prompt at most
/// three times per 365 days), but we add our own layer to avoid annoying users who have
/// already reviewed or declined.
@MainActor
enum AppReviewService {
    private static let logger = Logger(subsystem: "com.saneclip.app", category: "AppReview")

    // MARK: - Storage Keys

    private static let lastReviewPromptDateKey = "saneclip.review.last_prompt_date"
    private static let positiveActionsCountKey = "saneclip.review.positive_actions_count"
    private static let hasEverReviewedKey = "saneclip.review.has_ever_reviewed"
    private static let reviewPromptCountKey = "saneclip.review.prompt_count"
    private static let appVersionLastPromptedKey = "saneclip.review.app_version_last_prompted"

    // MARK: - Configuration

    /// Minimum days between review prompts (our own rate limit on top of Apple's).
    private static let minimumDaysBetweenPrompts = 60

    /// Number of positive actions required before showing a prompt.
    private static let positiveActionsThreshold = 5

    /// Maximum prompts per app version.
    private static let maxPromptsPerVersion = 1

    /// App Store app ID for SaneClip.
    static let appStoreID = "6758898132"

    // MARK: - Positive Moments

    /// Records a positive user action that may eventually trigger a review prompt.
    ///
    /// Call this after meaningful positive moments like:
    /// - Successfully pasting from history
    /// - Using a snippet
    /// - Completing a paste stack workflow
    /// - Successfully importing/exporting history
    static func recordPositiveAction() {
        let count = UserDefaults.standard.integer(forKey: positiveActionsCountKey) + 1
        UserDefaults.standard.set(count, forKey: positiveActionsCountKey)
        logger.debug("Positive action recorded (count: \(count))")

        if shouldRequestReview(positiveActionCount: count) {
            requestReviewIfAppropriate()
        }
    }

    /// Determines if conditions are right to request a review.
    private static func shouldRequestReview(positiveActionCount: Int) -> Bool {
        guard positiveActionCount >= positiveActionsThreshold else {
            return false
        }

        guard !UserDefaults.standard.bool(forKey: hasEverReviewedKey) else {
            logger.debug("Skipping review prompt: user has previously reviewed")
            return false
        }

        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let lastPromptedVersion = UserDefaults.standard.string(forKey: appVersionLastPromptedKey) ?? ""
        let promptCount = UserDefaults.standard.integer(forKey: reviewPromptCountKey)

        if currentVersion == lastPromptedVersion, promptCount >= maxPromptsPerVersion {
            logger.debug("Skipping review prompt: already prompted for version \(currentVersion)")
            return false
        }

        if let lastPromptDate = UserDefaults.standard.object(forKey: lastReviewPromptDateKey) as? Date {
            let daysSinceLastPrompt = Calendar.current.dateComponents([.day], from: lastPromptDate, to: Date()).day ?? 0
            if daysSinceLastPrompt < minimumDaysBetweenPrompts {
                logger.debug("Skipping review prompt: only \(daysSinceLastPrompt) days since last prompt")
                return false
            }
        }

        return true
    }

    /// Requests a review using StoreKit if appropriate.
    private static func requestReviewIfAppropriate() {
        #if APP_STORE
            guard let controller = NSApplication.shared.keyWindow?.contentViewController else {
                logger.warning("No window available for review request")
                return
            }

            let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

            UserDefaults.standard.set(Date(), forKey: lastReviewPromptDateKey)
            UserDefaults.standard.set(currentVersion, forKey: appVersionLastPromptedKey)
            UserDefaults.standard.set(0, forKey: positiveActionsCountKey)

            let newPromptCount = UserDefaults.standard.integer(forKey: reviewPromptCountKey) + 1
            UserDefaults.standard.set(newPromptCount, forKey: reviewPromptCountKey)

            logger.info("Requesting App Store review (prompt #\(newPromptCount) for version \(currentVersion))")

            if #available(macOS 14.0, iOS 18.0, *) {
                AppStore.requestReview(in: controller)
            }
        #else
            logger.debug("Review request skipped: not an App Store build")
        #endif
    }

    // MARK: - Manual Review Request

    /// Opens the App Store review page directly.
    ///
    /// Use this for the "Rate SaneClip…" menu item, which should always work
    /// regardless of rate limiting.
    static func openAppStoreReviewPage() {
        guard let url = URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review") else {
            logger.error("Failed to create App Store review URL")
            return
        }

        logger.info("Opening App Store review page")
        UserDefaults.standard.set(true, forKey: hasEverReviewedKey)

        #if os(macOS)
            NSWorkspace.shared.open(url)
        #elseif os(iOS)
            UIApplication.shared.open(url)
        #endif
    }

    // MARK: - Testing

    /// Resets all review-related state. For testing only.
    static func resetForTesting() {
        UserDefaults.standard.removeObject(forKey: lastReviewPromptDateKey)
        UserDefaults.standard.removeObject(forKey: positiveActionsCountKey)
        UserDefaults.standard.removeObject(forKey: hasEverReviewedKey)
        UserDefaults.standard.removeObject(forKey: reviewPromptCountKey)
        UserDefaults.standard.removeObject(forKey: appVersionLastPromptedKey)
        logger.debug("Review service state reset for testing")
    }
}
