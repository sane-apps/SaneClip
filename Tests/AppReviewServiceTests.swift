import Foundation
@testable import SaneClip
import Testing

@MainActor
struct AppReviewServiceTests {
    @Test("The fifth copy qualifies once, with at least 60 days and a new version between requests")
    func limits() throws {
        let suite = "tests.saneclip.review.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var requests = 0
        func visit(_ version: String, _ days: Int) {
            let date = now.addingTimeInterval(Double(days) * 86400)
            AppReviewService.requestIfEligible(defaults: defaults, version: version, now: date) {
                requests += 1
            }
        }
        for _ in 0 ..< 4 { AppReviewService.recordPositiveAction(defaults: defaults) }
        visit("1", 0)
        #expect(requests == 0)
        AppReviewService.recordPositiveAction(defaults: defaults)
        visit("1", 0)
        #expect(requests == 1)
        visit("2", 61)
        #expect(requests == 1)
        for _ in 0 ..< 5 { AppReviewService.recordPositiveAction(defaults: defaults) }
        visit("1", 61)
        visit("2", 59)
        #expect(requests == 1)
        visit("2", 60)
        #expect(requests == 2)
    }

    @Test("The manual action links to SaneClip and suppresses later prompts")
    func manualReview() throws {
        let suite = "tests.saneclip.rate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AppReviewService.openAppStoreReviewPage(defaults: defaults) { url in
            #expect(url.absoluteString == "https://apps.apple.com/app/id6758898132?action=write-review")
            return true
        }
        for _ in 0 ..< 5 { AppReviewService.recordPositiveAction(defaults: defaults) }
        AppReviewService.requestIfEligible(defaults: defaults, version: "2") {
            Issue.record("Prompted after manual review")
        }
    }
}
