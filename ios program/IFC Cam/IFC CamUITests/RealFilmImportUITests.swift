import XCTest

final class RealFilmImportUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "importReview", "-normal.halfMode", "0"]
        app.launch()
    }

    @MainActor
    func testManualInversionArchiveAndShelfRoundTrip() throws {
        XCTAssertTrue(app.buttons["import.back"].waitForExistence(timeout: 3))
        let gold = app.buttons["film.choice.kodak-gold-200"]
        XCTAssertTrue(gold.waitForExistence(timeout: 8))
        gold.tap()
        XCTAssertTrue(gold.isSelected)
        attachScreenshot(named: "real-film-selection-scale-no-border")

        let camera = app.textFields["import.camera"]
        reveal(camera)
        camera.tap()
        camera.typeText("Nikon FM2")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        let lens = app.textFields["import.lens"]
        reveal(lens)
        lens.tap()
        lens.typeText("50mm f/1.4")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        let location = app.textFields["import.shootLocation"]
        reveal(location)
        location.tap()
        location.typeText("Urumqi")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }

        let invertAll = app.buttons["import.invertAll"]
        reveal(invertAll)
        invertAll.tap()
        let firstSwitch = app.buttons["import.invert.0"]
        XCTAssertTrue(firstSwitch.waitForExistence(timeout: 5))
        let inverted = NSPredicate(format: "value == %@", "Negative inverted")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: inverted, object: firstSwitch)], timeout: 8), .completed)

        let secondSwitch = app.buttons["import.invert.1"]
        reveal(secondSwitch)
        let enabled = NSPredicate(format: "enabled == 1")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: secondSwitch)], timeout: 8), .completed)
        secondSwitch.tap()
        let restored = NSPredicate(format: "value == %@", "Not inverted")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: restored, object: secondSwitch)], timeout: 8), .completed)

        app.buttons["import.seal"].tap()
        let importedTab = app.buttons["Imported"]
        XCTAssertTrue(importedTab.waitForExistence(timeout: 12))
        importedTab.tap()
        app.buttons["shelf.layoutToggle"].tap()
        let rollLink = app.buttons["shelf.rollLink"].firstMatch
        XCTAssertTrue(rollLink.waitForExistence(timeout: 8))
        rollLink.tap()

        let archive = app.buttons["rollDetail.archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        archive.tap()
        XCTAssertTrue(app.staticTexts["Kodak Gold 200"].waitForExistence(timeout: 5))
        reveal(app.staticTexts["Nikon FM2"])
        XCTAssertTrue(app.staticTexts["Nikon FM2"].exists)
        reveal(app.staticTexts["50mm f/1.4"])
        XCTAssertTrue(app.staticTexts["50mm f/1.4"].exists)
        reveal(app.staticTexts["Urumqi"])
        XCTAssertTrue(app.staticTexts["Urumqi"].exists)
        attachScreenshot(named: "real-film-archive")
    }

    private func reveal(_ element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 3), "无法滚动到 \(element.identifier)")
    }

    private func attachScreenshot(named name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class RealFilmShelfUITests: XCTestCase {
    @MainActor
    func testShelfAndListUseSelectedRealStock() throws {
        let app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "importedShelf", "-normal.halfMode", "0"]
        app.launch()

        let importedTab = app.buttons["Imported"]
        XCTAssertTrue(importedTab.waitForExistence(timeout: 10))
        importedTab.tap()
        XCTAssertTrue(app.staticTexts["Kodak Portra 400"].waitForExistence(timeout: 5))
        app.buttons["shelf.layoutToggle"].tap()
        XCTAssertTrue(app.staticTexts["Kodak Portra 400"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fujicolor C200"].exists)

        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "real-film-list"
        attachment.lifetime = .keepAlways
        add(attachment)

        let portra = app.buttons.matching(identifier: "shelf.rollLink")
            .matching(NSPredicate(format: "label CONTAINS %@", "Kodak Portra 400"))
            .firstMatch
        portra.tap()
        let archive = app.buttons["rollDetail.archive"]
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        archive.tap()
        XCTAssertTrue(app.staticTexts["Kodak Portra 400"].waitForExistence(timeout: 5))
        reveal(app, element: app.staticTexts["Nikon FM2"])
        XCTAssertTrue(app.staticTexts["Nikon FM2"].exists)
        reveal(app, element: app.staticTexts["50mm f/1.4"])
        XCTAssertTrue(app.staticTexts["50mm f/1.4"].exists)
        reveal(app, element: app.staticTexts["乌鲁木齐"])
        XCTAssertTrue(app.staticTexts["乌鲁木齐"].exists)
    }

    private func reveal(_ app: XCUIApplication, element: XCUIElement, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 3))
    }
}

final class OriginalFilmPickerUITests: XCTestCase {
    @MainActor
    func testScaleOnlySelectionStillLoadsCamera() throws {
        let app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "picker", "-normal.halfMode", "0"]
        app.launch()

        let daylight = app.buttons["film.choice.qingri100"]
        XCTAssertTrue(daylight.waitForExistence(timeout: 8))
        daylight.tap()
        XCTAssertTrue(daylight.isSelected)
        app.buttons["picker.load"].tap()
        XCTAssertTrue(app.staticTexts["Frame 1 ｜ 0 shots"].waitForExistence(timeout: 8))
    }
}

final class RealFilmArchiveEditUITests: XCTestCase {
    @MainActor
    func testEditImportedArchiveAndBackIcons() throws {
        let app = XCUIApplication(bundleIdentifier: "top.ifccam.app")
        app.launchArguments = ["-AppleLanguages", "(en)", "-G2Preview", "importedShelf", "-normal.halfMode", "0"]
        app.launch()

        app.buttons["Imported"].tap()
        app.buttons["shelf.layoutToggle"].tap()
        let portra = app.buttons.matching(identifier: "shelf.rollLink")
            .matching(NSPredicate(format: "label CONTAINS %@", "Kodak Portra 400"))
            .firstMatch
        portra.tap()
        app.buttons["rollDetail.archive"].tap()
        XCTAssertTrue(app.buttons["rollArchive.done"].waitForExistence(timeout: 5))
        app.buttons["rollArchive.edit"].tap()

        let camera = app.textFields["rollArchive.camera"]
        for _ in 0..<8 {
            if camera.exists && camera.isHittable { break }
            app.swipeUp()
        }
        camera.tap()
        camera.typeText(" · Contax G2")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        app.buttons["rollArchive.save"].tap()

        app.buttons["rollDetail.archive"].tap()
        XCTAssertTrue(app.staticTexts["Nikon FM2 · Contax G2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["rollArchive.done"].exists)
    }
}
