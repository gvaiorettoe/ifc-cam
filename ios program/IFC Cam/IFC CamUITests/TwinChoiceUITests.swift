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

    /// 竖屏写「记录一下」：键盘弹出后页面仍上图下文，编辑器保持输入焦点可以打字
    /// （此前键盘压低可用高度会切成左右排列、重建编辑器，键盘随即收起）。
    @MainActor
    func testNoteEditorKeepsFocusWhenKeyboardAppears() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "twinChoice"]
        app.launch()

        let record = app.buttons["twin.recordNote"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        record.tap()
        let editor = app.textViews["note.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "点按编辑器应弹出键盘")
        editor.typeText("Harbor at dusk")
        XCTAssertEqual(editor.value as? String, "Harbor at dusk")
        XCTAssertLessThan(editor.frame.maxY, app.keyboards.firstMatch.frame.minY + 1,
                          "编辑器应在键盘上方可见")
    }
}
