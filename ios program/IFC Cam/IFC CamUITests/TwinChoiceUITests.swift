import XCTest

final class TwinChoiceUITests: XCTestCase {
    @MainActor
    func testDarkChoiceAndCenteredExitAlert() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)",
                               "-G2Preview", "twinChoice",
                               "-settings.theme", "dark"]
        app.launch()

        XCTAssertTrue(app.buttons["Add a note"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Take another"].exists)
        app.buttons["twin.back"].tap()

        let alert = app.alerts["Leave this frame?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3),
                      "退出提示应为居中系统 alert，而非带箭头的气泡")
        XCTAssertTrue(alert.buttons["Save as 135 frame"].exists)
        XCTAssertTrue(alert.buttons["Discard this photo"].exists)
        alert.buttons["Keep shooting"].tap()
        XCTAssertTrue(app.buttons["Add a note"].exists)
    }
}
