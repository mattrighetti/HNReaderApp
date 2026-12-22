import XCTest

@MainActor
final class StoryDisplaySettingsUITests: XCTestCase {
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
            XCTAssertEqual(row.staticTexts["movq"].exists, username)
            XCTAssertEqual(row.staticTexts["34"].exists, points)
            XCTAssertTrue(row.staticTexts["6"].exists)

            row.tap()
            XCTAssertTrue(app.staticTexts["6 comments"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["View movq’s profile"].exists, username)
            XCTAssertEqual(app.staticTexts["34 points"].exists, points)
            XCTAssertTrue(app.buttons["View alex’s profile"].exists)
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
