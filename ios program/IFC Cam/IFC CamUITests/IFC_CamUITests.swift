//
//  IFC_CamUITests.swift
//  IFC CamUITests
//
//  启动冒烟：应用能正常启动。主路径走查见 MainPathUITests.swift；
//  模板自带的 launch performance 度量已从骨架阶段移除（性能基线待专项）。
//

import XCTest

final class IFC_CamUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestFixture", "empty"]
        app.launch()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10))
    }
}
