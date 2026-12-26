import XCTest

@MainActor
final class StoryDisplaySettingsUITests: XCTestCase {
    func testTabsPreserveDiscussion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]
        app.launch()

        let row = app.cells["story.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(app.tabBars.count, 0)
        XCTAssertTrue(app.buttons["Settings"].isHittable)
        row.tap()
        let discussion = app.collectionViews["discussion.list"]
        XCTAssertTrue(discussion.waitForExistence(timeout: 5))
        let tabY = app.buttons["Stories"].frame.midY
        XCTAssertGreaterThan(tabY, discussion.frame.midY)
        for tab in ["Search", "Saved", "Profile", "Stories"] {
            XCTAssertEqual(app.tabBars.count, 0, "Only the floating tab bar should be visible")
            XCTAssertEqual(app.buttons.matching(identifier: tab).count, 1, tab)
            let button = app.buttons[tab]
            XCTAssertEqual(button.frame.midY, tabY, accuracy: 1)
            button.tap()
            XCTAssertTrue(button.isSelected)
            if tab == "Stories" {
                XCTAssertTrue(discussion.waitForExistence(timeout: 3))
                XCTAssertTrue(discussion.isHittable)
            } else {
                XCTAssertTrue(discussion.waitForNonExistence(timeout: 3), tab)
            }
        }
    }

    func testDiscussionAfterResumeAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]
        app.launch()

        let row = app.cells["story.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()

        let discussions = app.collectionViews.matching(identifier: "discussion.list")
        let discussion = discussions.firstMatch
        func checkDiscussion() {
            XCTAssertTrue(discussion.waitForExistence(timeout: 5))
            XCTAssertEqual(discussions.count, 1)
            XCTAssertTrue(discussion.isHittable)
            XCTAssertTrue(discussion.staticTexts["movq.de"].exists)
        }
        checkDiscussion()
        let width = discussion.frame.width

        // Pressing Home can leave the app in the foreground on the Duo simulator.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").launch()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        checkDiscussion()
        XCTAssertEqual(discussion.frame.width, width, accuracy: 1)

        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(discussions.count, 0)
    }

    func testUsernameAndPointsInListAndDetail() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--story-list-fixture"]
        app.launch()

        func toggle(_ label: String) {
            app.buttons["Settings"].tap()
            let control = app.switches[label]
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            control.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: -40, dy: 0)).tap()
            app.buttons["Done"].tap()
        }

        func checkStory(username: Bool, points: Bool) {
            let row = app.cells["story.1"]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue(row.staticTexts["movq.de"].exists)
            XCTAssertEqual(row.staticTexts["movq"].exists, username)
            XCTAssertEqual(row.staticTexts["34 points"].exists, points)
            XCTAssertTrue(row.staticTexts["6 comments"].exists)

            row.tap()
            let discussion = app.collectionViews["discussion.list"]
            XCTAssertTrue(discussion.staticTexts["movq.de"].waitForExistence(timeout: 5))
            XCTAssertEqual(discussion.staticTexts.matching(identifier: "6 comments").count, 1)
            XCTAssertEqual(discussion.buttons["View movq’s profile"].exists, username)
            XCTAssertEqual(discussion.staticTexts["34 points"].exists, points)
            XCTAssertTrue(discussion.buttons["View alex’s profile"].exists)
            app.navigationBars.buttons.firstMatch.tap()
        }

        checkStory(username: true, points: true)
        toggle("Show submitter’s username")
        checkStory(username: false, points: true)
        toggle("Show points")
        checkStory(username: false, points: false)
        toggle("Show submitter’s username")
        checkStory(username: true, points: false)
    }
}
