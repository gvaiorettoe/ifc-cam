import XCTest

final class ShelfInteractionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-UITestFixture", "shelfPaging"]
        app.launch()
        app.buttons["home.entry.shelf"].tap()
        XCTAssertTrue(app.navigationBars["Rolls"].waitForExistence(timeout: 5))
        XCTAssertTrue(roll(named: "Shelf 01").waitForExistence(timeout: 5))
    }

    @MainActor
    func testHorizontalPagingShowsRollsBeyondFirstCabinet() {
        let firstPageRoll = roll(named: "Shelf 01")
        let secondPageRoll = roll(named: "Shelf 16")
        XCTAssertTrue(firstPageRoll.isHittable)
        XCTAssertFalse(secondPageRoll.isHittable)

        app.swipeLeft()
        XCTAssertTrue(secondPageRoll.waitForExistence(timeout: 4))
        XCTAssertTrue(secondPageRoll.isHittable)
        XCTAssertTrue(roll(named: "Shelf 17").isHittable)

        app.swipeRight()
        XCTAssertTrue(firstPageRoll.waitForExistence(timeout: 4))
        XCTAssertTrue(firstPageRoll.isHittable)
    }

    @MainActor
    func testDragToOccupiedAndEmptySlotsWithoutLosingContextMenu() {
        var source = roll(named: "Shelf 01")
        var target = roll(named: "Shelf 05")
        var targetFrame = target.frame
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        source.press(forDuration: 0.8, thenDragTo: target)
        assertRoll("Shelf 01", isAt: targetFrame)

        app.swipeLeft()
        source = roll(named: "Shelf 16")
        XCTAssertTrue(source.waitForExistence(timeout: 4))
        target = slot(17)
        // 空格表示移到当前页末尾；两卷时落在第二格，不保留后面的空洞。
        targetFrame = roll(named: "Shelf 17").frame
        XCTAssertTrue(target.exists)
        source.press(forDuration: 0.8, thenDragTo: target)
        assertRoll("Shelf 16", isAt: targetFrame)
        XCTAssertTrue(app.navigationBars["Rolls"].exists)

        roll(named: "Shelf 16").press(forDuration: 1.2)
        let delete = app.buttons["shelf.deleteRoll"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        XCTAssertTrue(app.buttons["shelf.deleteConfirm"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts[
            "The frames, finals, and originals of “Shelf 16” will be permanently deleted."
        ].exists)
        XCTAssertTrue(roll(named: "Shelf 16").exists)
    }

    private func roll(named name: String) -> XCUIElement {
        app.buttons.matching(identifier: "shelf.rollLink")
            .matching(NSPredicate(format: "label CONTAINS %@", name))
            .firstMatch
    }

    private func slot(_ index: Int) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "shelf.slot.\(index)")
            .firstMatch
    }

    private func assertRoll(_ name: String, isAt targetFrame: CGRect,
                            file: StaticString = #filePath, line: UInt = #line) {
        let moved = roll(named: name)
        XCTAssertTrue(moved.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertEqual(moved.frame.midX, targetFrame.midX, accuracy: 8, file: file, line: line)
        XCTAssertEqual(moved.frame.midY, targetFrame.midY, accuracy: 8, file: file, line: line)
    }
}
