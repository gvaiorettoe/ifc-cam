import XCTest

final class G2InteractionTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    @MainActor
    func testExtractionFirstColumn() throws {
        try assertExtraction(column: 0, name: "first")
    }

    @MainActor
    func testExtractionMiddleColumn() throws {
        try assertExtraction(column: 1, name: "middle")
    }

    @MainActor
    func testExtractionLastColumn() throws {
        try assertExtraction(column: 2, name: "last")
    }

    @MainActor
    func testReduceMotionKeepsDestination() throws {
        launch(reduceMotion: true)
        let firstRoll = app.buttons.matching(identifier: "shelf.rollLink").element(boundBy: 0)
        XCTAssertTrue(firstRoll.waitForExistence(timeout: 5))
        firstRoll.tap()
        XCTAssertTrue(app.staticTexts["‹ drag to browse ›"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testSeventhRollScrollsIntoView() throws {
        app.launchArguments = [
            "-G2Preview", "shelfTail",
            "-settings.language", "en",
            "-settings.theme", "cream",
        ]
        app.launch()
        app.swipeUp()

        let lastRoll = app.buttons.matching(identifier: "shelf.rollLink").element(boundBy: 6)
        for _ in 0..<3 where !(lastRoll.exists && lastRoll.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(lastRoll.waitForExistence(timeout: 5))
        XCTAssertTrue(lastRoll.isHittable)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "G2-seventh-roll-visible.png"
        attachment.lifetime = .keepAlways
        add(attachment)

        lastRoll.tap()
        XCTAssertTrue(app.staticTexts["‹ drag to browse ›"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launch(reduceMotion: Bool = false) {
        app.launchArguments = [
            "-G2Preview", "shelf",
            "-settings.language", "en",
            "-settings.theme", "cream",
        ]
        if reduceMotion {
            app.launchArguments += ["-settings.reduceMotion", "YES"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["shelf.layoutToggle"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertExtraction(column: Int, name: String) throws {
        launch()
        let roll = app.buttons.matching(identifier: "shelf.rollLink").element(boundBy: column)
        XCTAssertTrue(roll.waitForExistence(timeout: 5))
        roll.tap()

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "G2-extract-\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertTrue(app.staticTexts["‹ drag to browse ›"].waitForExistence(timeout: 5))
    }
}
