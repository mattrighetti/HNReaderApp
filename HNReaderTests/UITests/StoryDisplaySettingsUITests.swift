import XCTest

@MainActor
final class StoryDisplaySettingsUITests: XCTestCase {
    func testChangingReaderAppearance() {
        continueAfterFailure = false
        let appearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = appearance }
        XCUIDevice.shared.appearance = .dark
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]
        app.launch()

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func select(_ choice: String, from previous: String) {
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.buttons[previous].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons[previous].isSelected)
            app.buttons[choice].tap()
            XCTAssertTrue(app.buttons[choice].isSelected)
            if choice == "Charcoal" { capture("Appearance settings") }
            app.buttons["Done"].tap()
            XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
            capture("\(choice) feed")
        }

        XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
        capture("System dark")
        select("White", from: "System")

        XCUIDevice.shared.appearance = .light
        select("Black", from: "White")
        select("Charcoal", from: "Black")
        app.cells["story.1"].tap()
        XCTAssertTrue(app.collectionViews["discussion.list"].waitForExistence(timeout: 5))
        capture("Charcoal discussion")

        app.buttons["Saved"].tap()
        XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
        select("System", from: "Charcoal")
        XCUIDevice.shared.appearance = .dark
        app.buttons["Stories"].tap()
        XCTAssertTrue(app.collectionViews["discussion.list"].waitForExistence(timeout: 5))
        capture("System dark discussion")
    }

    func testDownloadAndRetryFromDetailToolbar() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture", "--fail-first-download"]
        app.launch()

        let story = app.cells["story.1"]
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        story.tap()

        let bar = app.navigationBars.firstMatch

        func capture(_ state: String) {
            let attachment = XCTAttachment(screenshot: bar.screenshot())
            attachment.name = "Offline toolbar — \(state)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let download = bar.buttons["Download for Offline Reading"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        let iconX = download.frame.midX
        XCTAssertLessThan(download.frame.width, 60)
        XCTAssertFalse(app.collectionViews["discussion.list"].buttons["Download for Offline Reading"].exists)
        capture("Download")
        download.tap()

        let failed = bar.buttons["Download Failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 5))
        capture("Failed")
        failed.tap()
        let alert = app.alerts["Download Failed"]
        XCTAssertTrue(alert.staticTexts["You’re offline. Reconnect to the internet and try again."]
            .waitForExistence(timeout: 3))
        alert.buttons["Retry Download"].tap()

        let indicators = bar.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Downloading for offline reading"))
        let progress = indicators.firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 3))
        XCTAssertEqual(indicators.count, 1)
        capture("Downloading")
        try await Task.sleep(for: .milliseconds(220))
        capture("Downloading, second frame")
        XCTAssertEqual(progress.frame.midX, iconX, accuracy: 2)

        let menu = bar.buttons["Offline Article"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertFalse(progress.exists)
        XCTAssertEqual(menu.frame.midX, iconX, accuracy: 2)
        capture("Ready")

        menu.tap()
        XCTAssertTrue(app.buttons["Read Offline"].waitForExistence(timeout: 3))
        app.buttons["Delete Download"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.buttons["Remove from Saved"].exists)

        download.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        menu.tap()
        app.buttons["Read Offline"].tap()
        XCTAssertTrue(app.webViews.staticTexts["This article is saved on your device."].waitForExistence(timeout: 8))
    }

    func testUnsupportedDownloadExplainsFailureWithoutRetry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture", "--unsupported-download"]
        app.launch()

        let story = app.cells["story.1"]
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        story.tap()
        let bar = app.navigationBars.firstMatch
        bar.buttons["Download for Offline Reading"].tap()
        let failed = bar.buttons["Download Failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 5))
        failed.tap()
        let alert = app.alerts["Download Failed"]
        XCTAssertTrue(alert.staticTexts["Only web pages, plain text and PDFs can be saved offline."]
            .waitForExistence(timeout: 3))
        XCTAssertFalse(alert.buttons["Retry Download"].exists)
        alert.buttons["OK"].tap()
        XCTAssertTrue(bar.buttons["Remove from Saved"].exists)
        XCTAssertTrue(failed.exists)
    }

    func testStoryRowsOnlyIndicateCompletedDownloads() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture", "--fail-first-download"]
        app.launch()

        let story = app.cells["story.1"]
        let arrow = story.images["Available offline"]
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        XCTAssertFalse(story.buttons["Download"].exists)
        XCTAssertFalse(arrow.exists)
        story.tap()

        let bar = app.navigationBars.firstMatch
        bar.buttons["Download for Offline Reading"].tap()
        let failed = bar.buttons["Download Failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 5))
        app.buttons["Saved"].tap()
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        XCTAssertFalse(story.buttons["Retry Download"].exists)
        XCTAssertFalse(story.buttons["Download Failed"].exists)
        XCTAssertFalse(arrow.exists)
        let height = story.frame.height

        app.buttons["Stories"].tap()
        failed.tap()
        app.alerts["Download Failed"].buttons["Retry Download"].tap()
        app.buttons["Saved"].tap()
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        XCTAssertFalse(story.staticTexts["Downloading…"].exists)
        XCTAssertTrue(arrow.waitForExistence(timeout: 6))
        XCTAssertFalse(story.buttons["Available offline"].exists)
        XCTAssertFalse(story.staticTexts["Offline"].exists)
        XCTAssertEqual(story.frame.height, height, accuracy: 3)
    }

    func testReadDownloadedArticleFromSaved() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]
        app.launch()

        let story = app.cells["story.3"]
        XCTAssertTrue(story.waitForExistence(timeout: 5))
        story.tap()
        app.buttons["Save Story"].tap()

        let bar = app.navigationBars.firstMatch
        let download = bar.buttons["Download for Offline Reading"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertFalse(bar.descendants(matching: .any)["Downloading for offline reading"].exists)
        XCTAssertTrue(bar.buttons["Remove from Saved"].exists)
        download.tap()

        let menu = bar.buttons["Offline Article"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))

        app.buttons["Saved"].tap()
        let offline = story.images["Available offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 5))

        let source = story.staticTexts["example.com"]
        let title = story.staticTexts[
            "A surprisingly small compiler, built from first principles and a little curiosity"
        ]
        XCTAssertEqual(offline.frame.midY, source.frame.midY, accuracy: 3)
        XCTAssertLessThan(title.frame.minY - source.frame.maxY, source.frame.height)

        story.tap()
        menu.tap()
        app.buttons["Read Offline"].tap()
        XCTAssertTrue(app.webViews.staticTexts["This article is saved on your device."].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()

        app.buttons["Remove from Saved"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 3))
    }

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
