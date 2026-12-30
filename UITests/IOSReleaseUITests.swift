import XCTest

/// Uses the iPhone and iPad app, its share sheet and its widgets the way a customer does, and saves a picture of each step.
/// Run with scripts/ios_release_check.sh. Every step uses the simulator's own empty clip store.
final class IOSReleaseUITests: XCTestCase {
    private static let sharedLink = "https://example.com/"
    private let app = XCUIApplication()
    private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        // The script writes the picture folder here. Shared build tools drop settings passed to the test runner.
        let note = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("outputs/customer-ui/ios-release/picture-folder.txt")
        guard let path = try? String(contentsOf: note, encoding: .utf8) else {
            throw XCTSkip("Run scripts/ios_release_check.sh")
        }
        directory = URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        if let run = testRun, run.failureCount > 0, directory != nil {
            let test = name.filter { $0.isLetter || $0.isNumber }
            snap("failure-\(test)")
            let tree = [home, app, safari].map(\.debugDescription).joined(separator: "\n\n")
            try? tree.write(to: directory.appendingPathComponent("failure-\(test).txt"), atomically: true, encoding: .utf8)
        }
        super.tearDown()
    }

    // The tests run in name order. Each one builds on the clips the one before it saved.

    func test1FirstLaunch() {
        app.launch()
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 30), "Welcome pages did not open")
        snap("01-welcome-1")
        for page in 2 ... 9 where app.buttons["Next"].exists {
            app.buttons["Next"].tap()
            snap("01-welcome-\(page)")
        }
        app.buttons["Get Started"].tap()
        XCTAssertTrue(app.staticTexts["No Clips Yet"].waitForExistence(timeout: 10), "A new install must start empty")
        snap("02-history-empty")
        open("Pinned")
        XCTAssertTrue(app.staticTexts["No Pinned Clips"].waitForExistence(timeout: 10))
        snap("03-pinned-empty")
        open("Settings")
        XCTAssertTrue(app.staticTexts["Sync"].waitForExistence(timeout: 10))
        snap("04-settings")
        app.swipeUp()
        snap("05-settings-end")
    }

    func test2ShareSheetSavesClip() throws {
        safari.launch()
        try safari.open(XCTUnwrap(URL(string: Self.sharedLink)))
        XCTAssertTrue(safari.descendants(matching: .any)["Example Domain"].firstMatch.waitForExistence(timeout: 60), "The test page did not load")
        openShareSheet()
        let choice = safari.descendants(matching: .any)
            .matching(NSPredicate(format: "label IN {'Save to SaneClip', 'SaneClip'}")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 20), "SaneClip is missing from the share sheet")
        snap("06-share-sheet")
        choice.tap()
        let post = safari.buttons["Post"]
        XCTAssertTrue(post.waitForExistence(timeout: 20), "The SaneClip share panel did not open")
        snap("07-share-panel")
        post.tap()
        XCTAssertTrue(post.waitForNonExistence(timeout: 20), "The share panel did not close")

        launchApp()
        XCTAssertTrue(sharedClip.waitForExistence(timeout: 15), "The shared link is not in History")
        snap("08-history-shared-clip")
    }

    func test3PinDetailsAndRelaunch() {
        launchApp()
        XCTAssertTrue(sharedClip.waitForExistence(timeout: 15))
        sharedClip.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 10))
        snap("09-clip-menu")
        app.buttons["Pin"].tap()
        open("Pinned")
        XCTAssertTrue(sharedClip.waitForExistence(timeout: 10), "The pinned clip is not on Pinned")
        snap("10-pinned")
        sharedClip.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 10))
        app.buttons["Details"].tap()
        sleep(2)
        snap("11-details")

        launchApp()
        open("Pinned")
        XCTAssertTrue(sharedClip.waitForExistence(timeout: 15), "The pin was lost after closing the app")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        snap("12-pinned-landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    func test4WidgetsShowOwnClips() {
        for (index, widget) in ["Recent Clips", "Pinned Clips"].enumerated() {
            addWidget(widget, picture: "1\(3 + index)-gallery-\(widget.filter(\.isLetter))")
        }
        XCUIDevice.shared.press(.home)
        sleep(4)
        // The second widget pushes the first one to the next Home Screen page.
        var own = 0
        for page in 1 ... 2 {
            snap("15-home-widgets-\(page)")
            own += home.staticTexts.matching(NSPredicate(format: "label CONTAINS 'example.com'")).allElementsBoundByIndex
                .count { home.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            for sample in ["Sample clipboard text", "Email signature", "Weekly standup notes"] {
                let shown = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", sample))
                XCTAssertEqual(shown.count, 0, "A widget shows the sample '\(sample)'")
            }
            home.swipeLeft()
            sleep(2)
        }
        XCTAssertGreaterThanOrEqual(own, 2, "Both widgets must show the shared clip")
    }

    func test5DeleteStaysDeleted() {
        launchApp()
        XCTAssertTrue(sharedClip.waitForExistence(timeout: 15))
        for _ in 0 ..< 5 where sharedClip.exists {
            sharedClip.press(forDuration: 1.3)
            XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 10))
            app.buttons["Delete"].tap()
            sleep(2)
        }
        launchApp()
        XCTAssertFalse(sharedClip.waitForExistence(timeout: 5), "A deleted clip came back")
        open("Pinned")
        XCTAssertFalse(sharedClip.waitForExistence(timeout: 5), "A deleted clip is still pinned")
        snap("16-after-delete")
    }

    // MARK: - Steps

    private var sharedClip: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'example.com'")).firstMatch
    }

    private func launchApp() {
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 30))
    }

    private func open(_ tab: String) {
        app.buttons[tab].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[tab].waitForExistence(timeout: 10))
    }

    private func openShareSheet() {
        let share = safari.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label == 'Share'")).firstMatch
        if !share.waitForExistence(timeout: 5) {
            let more = safari.buttons.matching(
                NSPredicate(format: "identifier CONTAINS 'MoreMenu' OR label IN {'More', 'Page Menu'}")
            ).firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 10), "Safari shows no Share or More button")
            more.tap()
        }
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        share.tap()
    }

    private func addWidget(_ widget: String, picture: String) {
        XCUIDevice.shared.press(.home)
        sleep(2)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2.5)
        let edit = home.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "The Home Screen did not enter editing")
        edit.tap()
        home.buttons["Add Widget"].firstMatch.tap()
        let search = home.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20), "The widget gallery did not open")
        search.tap()
        search.typeText("SaneClip")
        sleep(3)
        let row = home.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'SaneClip'"))
            .allElementsBoundByIndex.last { $0.isHittable && $0.elementType != .icon && $0.elementType != .searchField }
        XCTAssertNotNil(row, "SaneClip is missing from the widget gallery")
        row?.tap()
        XCTAssertTrue(home.staticTexts["Recent Clips"].firstMatch.waitForExistence(timeout: 15))
        // The gallery lists every size of Recent Clips first, then Pinned Clips.
        let title = home.staticTexts[widget].firstMatch
        for _ in 0 ..< 6 where !(title.exists && title.isHittable) {
            home.swipeLeft()
            sleep(1)
        }
        XCTAssertTrue(title.isHittable, "\(widget) is missing from the widget gallery")
        snap(picture)
        home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        sleep(2)
        if home.buttons["Done"].exists { home.buttons["Done"].tap() }
        sleep(2)
    }

    private func snap(_ name: String) {
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("\(name).png"))
    }
}
