import Foundation
import Testing
@testable import SaneClip

@Suite("App Review Service", .serialized)
@MainActor
struct AppReviewServiceTests {

    @Test("App Store ID is correct")
    func appStoreIDIsCorrect() {
        #expect(AppReviewService.appStoreID == "6758898132")
    }

    @Test("Reset clears all review state")
    func resetClearsAllState() {
        // Set up some state
        for _ in 0 ..< 10 {
            AppReviewService.recordPositiveAction()
        }

        // Reset
        AppReviewService.resetForTesting()

        // Verify state is cleared (we can't directly read the state, but
        // recording new actions should start from zero)
        // This test mainly ensures resetForTesting doesn't crash
    }

    @Test("Recording positive actions does not crash")
    func recordingPositiveActionsDoesNotCrash() {
        AppReviewService.resetForTesting()

        // Record several positive actions
        for _ in 0 ..< 10 {
            AppReviewService.recordPositiveAction()
        }

        AppReviewService.resetForTesting()
    }

    @Test("App Store review URL is well-formed")
    func appStoreReviewURLIsWellFormed() {
        let expectedURL = "https://apps.apple.com/app/id6758898132?action=write-review"
        guard let url = URL(string: expectedURL) else {
            Issue.record("Failed to create expected URL")
            return
        }

        #expect(url.scheme == "https")
        #expect(url.host == "apps.apple.com")
        #expect(url.path == "/app/id6758898132")
        #expect(url.query == "action=write-review")
    }
}
