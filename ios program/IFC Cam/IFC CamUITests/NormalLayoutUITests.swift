import XCTest

final class NormalLayoutUITests: XCTestCase {
    @MainActor
    func testTwinLayoutWhenRotationUnlockedFollowsInterfaceOrientation() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }

        let app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "twinNote", "-normal.halfMode", "0"]
        app.launch()

        XCTAssertTrue(app.otherElements["twin.filmstrip.portrait"].waitForExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.otherElements["twin.filmstrip.landscape"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["twin.filmstrip.portrait"].exists)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.otherElements["twin.filmstrip.portrait"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["twin.filmstrip.landscape"].exists)
    }
}
