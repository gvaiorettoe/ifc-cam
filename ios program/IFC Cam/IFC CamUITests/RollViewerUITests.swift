//
//  RollViewerUITests.swift
//  IFC CamUITests
//
//  胶卷详情里的黑底看图页：浅色主题下状态栏应为浅色字（此前黑字压黑底看不见），
//  关掉看图回到浅色胶卷详情后恢复深色字。夹具 seeded 自带一卷已成片（含成片文件）。
//

import XCTest

final class RollViewerUITests: XCTestCase {

    @MainActor
    func testRollViewerStatusBarReadableInLightTheme() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0",
                               "-UITestFixture", "seeded", "-settings.theme", "cream"]
        app.launch()

        // 胶卷架 → 列表视图 → 已成片 → 第一卷
        app.buttons["home.entry.shelf"].tap()
        let layoutToggle = app.buttons["shelf.layoutToggle"]
        XCTAssertTrue(layoutToggle.waitForExistence(timeout: 8))
        layoutToggle.tap()
        app.buttons["Developed"].tap()
        let roll = app.buttons.matching(identifier: "shelf.rollLink").firstMatch
        XCTAssertTrue(roll.waitForExistence(timeout: 10), "夹具应有已成片卷")
        roll.tap()

        let frame = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'rollDetail.frame.'")).firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 8))
        XCTAssertLessThan(app.waitForDarkStatusBarText(), 60, "浅色胶卷详情页上状态栏应为深色字")

        frame.tap()
        let close = app.buttons["rollViewer.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "点画格应打开看图页")
        XCTAssertGreaterThan(app.waitForLightStatusBarText(), 200, "黑底看图页的状态栏应为浅色字")

        close.tap()
        XCTAssertTrue(frame.waitForExistence(timeout: 5))
        XCTAssertLessThan(app.waitForDarkStatusBarText(), 60, "关掉看图后状态栏应恢复深色字")
    }
}
