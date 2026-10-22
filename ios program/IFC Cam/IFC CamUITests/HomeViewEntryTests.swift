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
            "-UITestFixture", "empty",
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

    /// 回忆卡：空库也保留可见入口，点击进回忆列表（空态页）。
    @MainActor
    func testMemoryCardEntryKeepsVisibleAndRoutes() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-settings.language", "system",
            "-settings.theme", "cream",
            "-settings.accent", "default",
            "-UITestFixture", "empty",
        ]
        app.launch()

        let card = app.buttons["home.memoryCard"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)
        XCTAssertTrue(card.isHittable)
        card.tap()

        let navigationBar = app.navigationBars["Memories"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
        navigationBar.buttons["Film Camera"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }
}
