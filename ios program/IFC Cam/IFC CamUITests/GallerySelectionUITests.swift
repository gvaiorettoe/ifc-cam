//
//  GallerySelectionUITests.swift
//  IFC CamUITests
//
//  图库照片页长按选片走查（对齐 Web 相册 / 苹果原生相册：长按进入多选）。
//  强制英文启动（-AppleLanguages），关键控件经 accessibilityIdentifier 定位。
//

import XCTest

final class GallerySelectionUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // 模拟器无真实相机输入，普通模式拍不了照：用 normalSeed 夹具直接种 3 张
        // 确定性合成原片（DEBUG-only），走首页 → 图库照片页验证选片交互。
        app.launchArguments = ["-AppleLanguages", "(en)", "-UITestFixture", "normalSeed", "-normal.halfMode", "0"]
        app.launch()
    }

    /// 长按照片进入多选：底部选择栏出现（删除/分享可用），且抬手不误开详情页。
    @MainActor
    func testLongPressEntersSelectionMode() throws {
        // 首页 → 图库（照片页列出夹具的 3 张合成原片）
        app.buttons["home.entry.gallery"].tap()

        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5))
        let cell = app.buttons["gallery.photoCell"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10))

        // 长按（0.45s 阈值）进入多选
        cell.press(forDuration: 1.2)

        // 选择栏出现：删除 / 分享按钮随选择栏展示
        XCTAssertTrue(app.buttons["gallery.delete"].waitForExistence(timeout: 3),
                      "长按后应出现多选操作栏")
        XCTAssertTrue(app.buttons["gallery.share"].exists)

        // 抬手点按被抑制：不应误开详情页（详情页才有 detail.delete）
        XCTAssertFalse(app.buttons["detail.delete"].exists,
                       "长按结束的抬手不应打开详情页")

        // 右上「选择」按钮变为「取消」：再点一下退出多选，操作栏收起
        let selectToggle = app.buttons["gallery.select"]
        XCTAssertTrue(selectToggle.exists)
        selectToggle.tap()
        XCTAssertFalse(app.buttons["gallery.delete"].exists,
                       "退出多选后操作栏应收起")
    }

    /// 详情页删除后留在浏览态并切到下一张（对齐苹果相册），删光才退回相册。
    @MainActor
    func testDetailDeleteAdvancesToNextPhoto() throws {
        // 首页 → 图库（夹具 3 张照片）
        app.buttons["home.entry.gallery"].tap()
        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5))
        let cells = app.buttons.matching(identifier: "gallery.photoCell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(cells.count, 3, "夹具应种 3 张照片")

        // 打开第一张详情
        cells.firstMatch.tap()
        XCTAssertTrue(app.buttons["detail.delete"].waitForExistence(timeout: 5))

        // 连删两张：每次都留在详情页并切到下一张，而不是返回相册
        for _ in 0..<2 {
            app.buttons["detail.delete"].tap()
            let confirm = app.buttons["detail.deleteConfirm"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 3), "删除确认弹层应出现")
            XCTAssertFalse(app.staticTexts["Delete This Photo?"].exists,
                           "系统相册样式不显示问句标题")
            XCTAssertTrue(app.staticTexts["This photo will be removed from your library and kept in Recently Deleted for 30 days."].exists,
                          "应显示最近删除 30 天说明")
            XCTAssertEqual(confirm.label, "Delete Photo")
            confirm.tap()
            XCTAssertTrue(app.buttons["detail.delete"].waitForExistence(timeout: 5),
                          "删除后应留在详情页切到下一张，而不是返回相册")
        }

        // 删除最后一张：删光后退回相册并显示空态
        app.buttons["detail.delete"].tap()
        let confirm = app.buttons["detail.deleteConfirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5),
                      "删光后应退回相册")
        XCTAssertTrue(app.staticTexts["No photos yet"].waitForExistence(timeout: 5),
                      "删光后相册应显示空态")
    }

    /// 选择模式沿真实拖动路径连续选中；从已选项出发反向拖动则连续取消。
    @MainActor
    func testDragSelectsAndDeselectsVisitedPhotos() throws {
        app.buttons["home.entry.gallery"].tap()
        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5))
        let cells = app.buttons.matching(identifier: "gallery.photoCell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(cells.count, 3)
        app.buttons["gallery.select"].tap()

        let first = cells.element(boundBy: 0).coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let third = cells.element(boundBy: 2).coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        first.press(forDuration: 0.1, thenDragTo: third)

        let count = app.staticTexts["gallery.selectedCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        XCTAssertEqual(count.label, "3 Selected")
        XCTAssertFalse(app.buttons["detail.delete"].exists)

        third.press(forDuration: 0.1, thenDragTo: first)
        XCTAssertEqual(count.label, "0 Selected")
        XCTAssertFalse(app.buttons["detail.delete"].exists)
    }

    /// 按住第一格超过长按阈值后，不抬手直接拖到第三格。
    @MainActor
    func testLongPressThenDragSelectsRange() throws {
        app.buttons["home.entry.gallery"].tap()
        let cells = app.buttons.matching(identifier: "gallery.photoCell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(cells.count, 3)

        let first = cells.element(boundBy: 0).coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let third = cells.element(boundBy: 2).coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        first.press(forDuration: 0.7, thenDragTo: third)

        let count = app.staticTexts["gallery.selectedCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        XCTAssertEqual(count.label, "3 Selected")
        XCTAssertFalse(app.buttons["detail.delete"].exists)
    }

    @MainActor
    func testRecentlyDeletedCanRestorePhoto() throws {
        app.buttons["home.entry.gallery"].tap()
        let cells = app.buttons.matching(identifier: "gallery.photoCell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        cells.firstMatch.tap()
        app.buttons["detail.delete"].tap()
        let confirm = app.buttons["detail.deleteConfirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(cells.count, 2)

        app.buttons["gallery.recentlyDeletedMenu"].tap()
        app.buttons["gallery.recentlyDeletedOpen"].tap()
        let back = app.buttons["gallery.recentlyDeletedBack"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "最近删除应在左上角提供返回键")
        XCTAssertFalse(app.buttons["Done"].exists, "右上角不再显示“好了”")

        let deletedCell = app.buttons["recentlyDeleted.photoCell"].firstMatch
        XCTAssertTrue(deletedCell.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["gallery.restorePhoto"].exists,
                       "网格内不直接放恢复按钮，恢复操作归入照片详情")
        deletedCell.tap()

        let restore = app.buttons["recentlyDeleted.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "恢复后返回最近删除网格")
        XCTAssertFalse(deletedCell.exists, "已恢复照片不再留在最近删除中")
        back.tap()
        XCTAssertEqual(cells.count, 3)
    }
}
