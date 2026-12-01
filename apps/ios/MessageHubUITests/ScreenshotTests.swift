import XCTest

/// Smoke test and screenshots, like the desktop workflow's: the sign-in screen, then the demo hub's inbox, a chat,
/// search, the message box and New Message. CI attaches the screenshots to the run (screenshots-ios).
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testSignInScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-reset"]
        app.launch()
        XCTAssertTrue(app.buttons["signIn"].waitForExistence(timeout: 15))
        shot(app, "01-sign-in")
    }

    func testDemoTour() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()

        let ana = app.descendants(matching: .any)["thread-p1"].firstMatch
        XCTAssertTrue(ana.waitForExistence(timeout: 15), "the demo inbox should list Ana")
        sleep(1)
        shot(app, "02-inbox")

        // The row, not its avatar: tap the row's name.
        let anaName = app.staticTexts["Ana Lopez"].firstMatch
        if anaName.exists && anaName.isHittable { anaName.tap() } else { ana.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["composerField"].firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        shot(app, "03-chat")

        let suggest = app.buttons["suggestReplies"].firstMatch
        if suggest.waitForExistence(timeout: 5) {
            suggest.tap()
            sleep(2)
            shot(app, "03b-suggested-replies")
        }

        let field = app.descendants(matching: .any)["composerField"].firstMatch
        field.tap()
        field.typeText("Hello :smi")
        sleep(1)
        shot(app, "04-composer-emoji")

        // Back to the inbox (iPhone) and search.
        if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("dinner plans")
            sleep(3)
            shot(app, "05-search")
            let ask = app.buttons["askAI"].firstMatch
            if ask.waitForExistence(timeout: 5) {
                ask.tap()
                sleep(2)
                shot(app, "05b-ask-ai")
            }
        }

        // Start again from the inbox (the search's close button differs between iOS versions).
        app.terminate()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["thread-c2"].firstMatch.waitForExistence(timeout: 15))

        let group = app.descendants(matching: .any)["thread-c2"].firstMatch
        if group.waitForExistence(timeout: 5) {
            let name = app.staticTexts["Ski Trip"].firstMatch
            if name.exists && name.isHittable { name.tap() } else { group.tap() }
            sleep(2)
            shot(app, "06-group-chat")
            if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
        }

        let compose = app.buttons["newMessage"].firstMatch
        if compose.waitForExistence(timeout: 5) {
            compose.tap()
            sleep(1)
            shot(app, "07-new-message")
        }
    }
}
