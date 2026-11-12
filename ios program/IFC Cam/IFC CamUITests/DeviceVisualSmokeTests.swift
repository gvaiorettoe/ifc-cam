import XCTest

/// Read-only device smoke checks. Launch overrides do not change saved preferences.
final class DeviceVisualSmokeTests: XCTestCase {
    @MainActor
    func testFiveLanguagesInBothThemesKeepMainRoutesReachable() {
        for language in ["zh-Hans", "zh-Hant", "en", "ja", "ko"] {
            for theme in ["cream", "darkroom"] {
                let app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
                app.launchArguments = ["-settings.language", language,
                                       "-settings.theme", theme,
                                       "-normal.halfMode", "0"]
                app.launch()

                XCTAssertTrue(app.buttons["home.normalCard"].waitForExistence(timeout: 10), "\(language) \(theme) normal card")
                XCTAssertTrue(app.buttons["home.filmCard"].exists, "\(language) \(theme) film card")
                XCTAssertTrue(app.buttons["home.entry.gallery"].exists, "\(language) \(theme) gallery entry")
                XCTAssertTrue(app.buttons["home.entry.shelf"].exists, "\(language) \(theme) shelf entry")

                app.buttons["home.entry.gallery"].tap()
                XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10), "\(language) \(theme) gallery")
                app.navigationBars.buttons.firstMatch.tap()

                app.buttons["home.entry.shelf"].tap()
                XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10), "\(language) \(theme) shelf")
                app.navigationBars.buttons.firstMatch.tap()

                app.buttons["home.normalCard"].tap()
                XCTAssertTrue(app.buttons["camera.shutter"].waitForExistence(timeout: 10), "\(language) \(theme) camera")
                app.terminate()
            }
        }
    }
}
