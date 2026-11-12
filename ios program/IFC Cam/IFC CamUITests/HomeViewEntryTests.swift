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
            XCTAssertTrue(entry.isHittable)
            if identifier == "home.entry.settings" {
                // 设置键改为系统工具栏玻璃圆（与胶卷册右上角同口径，见 TopBarButtons.swift）：
                // 辅助功能框只含图标（约 36pt），可点范围是整颗 44pt 圆。
                // 点在图标框外、圆内（距中心 20pt），仍应进入设置页。
                entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .withOffset(CGVector(dx: 0, dy: 20))
                    .tap()
            } else {
                XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
                entry.tap()
            }

            let navigationBar = app.navigationBars[title]
            XCTAssertTrue(navigationBar.waitForExistence(timeout: 5))
            navigationBar.buttons["IFC Cam"].tap()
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
        navigationBar.buttons["IFC Cam"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }
}
