import UIKit
import XCTest

@MainActor
final class StoryDisplaySettingsUITests: XCTestCase {
    /// Sample in sRGB even when the simulator captures a Display P3 screenshot.
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(context) {
            Array(UnsafeBufferPointer(start: bytes, count: image.width * image.height * 4))
        }
    }

    private func assertBackground(
        _ shot: XCUIScreenshot, rgb: [Int], at point: CGPoint = CGPoint(x: 0.5, y: 0.62),
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let image = try XCTUnwrap(shot.image.cgImage)
        let rect = CGRect(x: CGFloat(image.width) * point.x, y: CGFloat(image.height) * point.y, width: 2, height: 2)
        let sample = try pixels(XCTUnwrap(image.cropping(to: rect)))
        for channel in 0 ..< 3 {
            XCTAssertEqual(Int(sample[channel]), rgb[channel], accuracy: 2, file: file, line: line)
        }
    }

    private func openDiscussion(_ app: XCUIApplication, appearance: String) {
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        app.buttons[appearance].tap()
        app.buttons["Done"].tap()
        app.cells["story.1"].tap()
        XCTAssertTrue(app.collectionViews["discussion.list"].waitForExistence(timeout: 5))
    }

    func testSharingAgainstDeviceAppearance() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]

        func checkShareSheet(_ choice: String, open: () -> Void) throws {
            device.appearance = choice == "White" ? .dark : .light
            openDiscussion(app, appearance: choice)
            open()
            let copy = app.cells["Copy"]
            XCTAssertTrue(copy.waitForExistence(timeout: 15))
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(choice) share sheet"
            attachment.lifetime = .keepAlways
            add(attachment)
            // The native material varies by OS. Check the dominant light/dark tone of a system action.
            let bytes = try pixels(XCTUnwrap(copy.screenshot().image.cgImage))
            let pixelCount = bytes.count / 4
            let light = stride(from: 1, to: bytes.count, by: 4).count { bytes[$0] > 127 }
            XCTAssertEqual(light > pixelCount / 2, choice == "White", choice)
            app.terminate()
        }

        try checkShareSheet("Black") {
            let share = NSPredicate(format: "label BEGINSWITH 'Share'")
            app.navigationBars.firstMatch.buttons.matching(share).firstMatch.tap()
        }
        try checkShareSheet("White") {
            app.cells["comment.400"].press(forDuration: 1)
            app.buttons["Share Comment"].tap()
        }
        try checkShareSheet("Charcoal") {
            app.cells["comment.400"].press(forDuration: 1)
            app.buttons["comment.image.export.400"].tap()
            XCTAssertTrue(app.images["comment.image.preview"].waitForExistence(timeout: 10))
            app.buttons["Share Image"].tap()
        }
    }

    private func openOfflineArticle(_ app: XCUIApplication, appearance: String) {
        openDiscussion(app, appearance: appearance)
        let bar = app.navigationBars.firstMatch
        bar.buttons["Download for Offline Reading"].tap()
        let offline = bar.buttons["Offline Article"]
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
        offline.tap()
        app.buttons["Read Offline"].tap()
    }

    func testOfflineDocumentPresentation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture", "--offline-pdf"]
        openOfflineArticle(app, appearance: "Charcoal")
        XCTAssertTrue(app.staticTexts["Reading an offline PDF"].waitForExistence(timeout: 8))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Charcoal PDF"
        attachment.lifetime = .keepAlways
        add(attachment)
        let viewer = app.descendants(matching: .any)["offline.pdf"].screenshot()
        try assertBackground(viewer, rgb: [32, 33, 36], at: CGPoint(x: 0.5, y: 0.92))
    }

    func testOfflineReadingAgainstDeviceAppearance() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }

        let app = XCUIApplication()
        app.launchArguments = ["--reader-tabs-fixture"]
        let cases = [("White", [255, 255, 255]), ("Black", [0, 0, 0]), ("Charcoal", [32, 33, 36])]
        for (choice, rgb) in cases {
            device.appearance = choice == "White" ? .dark : .light
            openOfflineArticle(app, appearance: choice)
            let text = app.webViews.staticTexts["This article is saved on your device."]
            XCTAssertTrue(text.waitForExistence(timeout: 8))
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(choice) offline"
            attachment.lifetime = .keepAlways
            add(attachment)
            try assertBackground(app.webViews.firstMatch.screenshot(), rgb: rgb)
            // The accessibility element still exists if the text is invisible.
            let ink = try pixels(XCTUnwrap(text.screenshot().image.cgImage))
            let red = stride(from: 0, to: ink.count, by: 4)
            XCTAssertTrue(red.contains { choice == "White" ? ink[$0] < 80 : ink[$0] > 190 }, choice)
            app.terminate()
        }
    }

    func testChangingReaderAppearance() throws {
        continueAfterFailure = false
        let appearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = appearance }
        XCUIDevice.shared.appearance = .dark
        let app = XCUIApplication()
        let fixture = "HNREADER_APPEARANCE_TEST"
        app.launchEnvironment[fixture] = "start"
        addTeardownBlock { @MainActor in
            // Both launches need the same suite. Clear it even if an assertion fails.
            app.launchEnvironment[fixture] = "cleanup"
            app.launch()
            defer { app.terminate() }
            XCTAssertTrue(app.staticTexts["Reader fixture cleared"].waitForExistence(timeout: 5))
        }
        app.launch()

        @discardableResult
        func capture(_ name: String) -> XCUIScreenshot {
            let shot = app.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            return shot
        }

        func select(_ choice: String, from previous: String, rgb: [Int]) throws {
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.buttons[previous].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons[previous].isSelected)
            app.buttons[choice].tap()
            XCTAssertTrue(app.buttons[choice].isSelected)
            if choice == "Charcoal" {
                capture("Appearance settings")
                let form = app.collectionViews.firstMatch.screenshot()
                try assertBackground(form, rgb: rgb, at: CGPoint(x: 0.02, y: 0.5))
                try assertBackground(app.buttons[choice].screenshot(), rgb: [48, 49, 52])
            }
            app.buttons["Done"].tap()
            XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
            try assertBackground(capture("\(choice) feed"), rgb: rgb)
        }

        XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
        try assertBackground(capture("System dark"), rgb: [0, 0, 0])
        try select("White", from: "System", rgb: [255, 255, 255])

        XCUIDevice.shared.appearance = .light
        try select("Black", from: "White", rgb: [0, 0, 0])
        try select("Charcoal", from: "Black", rgb: [32, 33, 36])
        app.buttons["Profile"].tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        // The card extends past the field on both compact and regular layouts.
        let card = CGPoint(x: (username.frame.maxX + 24) / app.frame.width, y: username.frame.midY / app.frame.height)
        try assertBackground(capture("Charcoal sign in"), rgb: [48, 49, 52], at: card)

        app.terminate()
        app.launchEnvironment[fixture] = "restore"
        app.launchArguments.append("--signed-in-profile")
        app.launch()
        XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
        let restored = capture("Restored Charcoal")
        // Check the reader behind the status bar separately from the table.
        try assertBackground(restored, rgb: [32, 33, 36], at: CGPoint(x: 0.35, y: 0.015))
        try assertBackground(restored, rgb: [32, 33, 36])
        app.buttons["Profile"].tap()
        let upvotes = app.buttons["Upvotes"]
        XCTAssertTrue(upvotes.waitForExistence(timeout: 5))
        let profile = capture("Charcoal profile")
        try assertBackground(profile, rgb: [32, 33, 36], at: CGPoint(x: 0.02, y: 0.5))
        let karma = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Karma'")).firstMatch
        let stats = CGPoint(x: 0.4, y: karma.frame.midY / app.frame.height)
        try assertBackground(profile, rgb: [48, 49, 52], at: stats)
        try assertBackground(upvotes.screenshot(), rgb: [48, 49, 52])
        app.buttons["Stories"].tap()
        app.cells["story.1"].tap()
        XCTAssertTrue(app.collectionViews["discussion.list"].waitForExistence(timeout: 5))
        try assertBackground(capture("Charcoal discussion"), rgb: [32, 33, 36], at: CGPoint(x: 0.5, y: 0.8))

        app.cells["comment.400"].press(forDuration: 1)
        let export = app.buttons["comment.image.export.400"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        XCTAssertTrue(app.images["comment.image.preview"].waitForExistence(timeout: 10))
        capture("Charcoal export")
        // Check the sheet margin, independent of the exported image's own palette.
        let form = app.collectionViews.firstMatch.screenshot()
        try assertBackground(form, rgb: [32, 33, 36], at: CGPoint(x: 0.02, y: 0.5))
        app.buttons["Close"].tap()

        app.buttons["Saved"].tap()
        XCTAssertTrue(app.cells["story.1"].waitForExistence(timeout: 5))
        try select("System", from: "Charcoal", rgb: [255, 255, 255])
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
