import XCTest

final class NormalFilmSelectionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-UITestFixture", "empty",
            "-normal.halfMode", "0",
            "-normal.filmSimID", "nuanyang400",
        ]
        app.launch()
        app.buttons["home.normalCard"].tap()
        XCTAssertTrue(app.buttons["camera.filmSimButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["暖色 400"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testNoFilterClearsSelectedFilm() {
        app.buttons["camera.filmSimButton"].tap()
        let noFilter = app.buttons["filmSim.noFilter"]
        XCTAssertTrue(noFilter.waitForExistence(timeout: 3))
        noFilter.tap()

        XCTAssertFalse(app.staticTexts["暖色 400"].exists)
        app.buttons["camera.filmSimButton"].tap()
        XCTAssertTrue(noFilter.waitForExistence(timeout: 3))
        XCTAssertTrue(noFilter.isSelected)
    }

    @MainActor
    func testCancelKeepsSelectedFilm() {
        app.buttons["camera.filmSimButton"].tap()
        XCTAssertTrue(app.buttons["filmSim.noFilter"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["暖色 400"].exists)
    }

    @MainActor
    func testCameraChromeAndCompactFormat() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let directory = repo.appendingPathComponent("tmp_verify/device", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cases = [
            ("en", "darkroom"),
            ("en", "cream"),
            ("zh-Hans", "cream"),
            ("zh-Hant", "cream"),
            ("ja", "cream"),
            ("ko", "cream"),
        ]
        for (language, theme) in cases {
            updateLaunchArgument("-AppleLanguages", value: "(\(language))")
            updateLaunchArgument("-settings.theme", value: theme)

            app.terminate()
            app.launch()
            app.buttons["home.normalCard"].tap()
            XCTAssertTrue(app.buttons["camera.filmSimButton"].waitForExistence(timeout: 5))
            try checkFormatAndCapture(mode: "normal", language: language, theme: theme, directory: directory)

            app.terminate()
            app.launch()
            app.buttons["home.filmCard"].tap()
            XCTAssertTrue(app.buttons["picker.load"].waitForExistence(timeout: 5))
            app.buttons["picker.load"].tap()
            XCTAssertTrue(app.buttons["film.shutter"].waitForExistence(timeout: 5))
            try checkFormatAndCapture(mode: "film", language: language, theme: theme, directory: directory)
        }
    }

    @MainActor
    private func updateLaunchArgument(_ key: String, value: String) {
        if let index = app.launchArguments.firstIndex(of: key), app.launchArguments.indices.contains(index + 1) {
            app.launchArguments[index + 1] = value
        } else {
            app.launchArguments.append(contentsOf: [key, value])
        }
    }

    @MainActor
    private func checkFormatAndCapture(mode: String, language: String, theme: String, directory: URL) throws {
        let format = app.segmentedControls["camera.formatSelector"]
        XCTAssertTrue(format.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(format.frame.width, 150)
        XCTAssertLessThan(format.frame.width, 300)
        let filename = "camera-\(mode)-\(language)-\(theme).png"
        try XCUIScreen.main.screenshot().pngRepresentation.write(
            to: directory.appendingPathComponent(filename))
    }
}
