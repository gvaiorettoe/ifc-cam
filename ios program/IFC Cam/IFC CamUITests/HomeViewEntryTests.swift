import XCTest

final class HomeViewEntryTests: XCTestCase {
    @MainActor
    func testEntriesKeepHitAreaAndRoutes() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-settings.language", "system",
            "-settings.theme", "cream",
            "-settings.accent", "default",
        ]
        app.launch()

        for identifier in ["home.normalCard", "home.filmCard"] {
            let card = app.buttons[identifier]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            XCTAssertEqual(card.frame.height, 157, accuracy: 0.5)
        }

        for (identifier, title) in [
            ("home.entry.gallery", "Album"),
            ("home.entry.shelf", "Rolls"),
            ("home.entry.settings", "Settings"),
        ] {
            let entry = app.buttons[identifier]
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
            XCTAssertTrue(entry.isHittable)
            entry.tap()

            let navigationBar = app.navigationBars[title]
            XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
            navigationBar.buttons["Film Camera"].tap()
            XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 5))
        }
    }
}
