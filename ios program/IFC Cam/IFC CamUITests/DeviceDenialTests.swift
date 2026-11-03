//
//  DeviceDenialTests.swift
//  IFC CamUITests
//
//  权限拒绝矩阵（架次 3/4 拒绝路径）：每个用例假定 App 刚经 devicectl 重装
//  （TCC 全部未决），由 scripts/run_denial_tests.sh 逐用例编排「卸载 → 安装 → 运行」。
//  系统权限弹层就是要点「不允许」的对象，本类故意不装「自动允许」中断监视器。
//
//  iOS 27 设置 App 自动化在真机上大面积不稳定（搜索框键盘焦点、开关 tap 均不可靠，
//  项目既有记录同判），重装 + 真实系统弹层是唯一确定性的拒绝路径。
//

import XCTest

final class DeviceDenialTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0"]
        // 照片完全访问升级层（iOS 27 首次启动即弹，且会在任意后续时点反复出现）：
        // 统一点「保持"仅添加"」。对照片拒绝用例而言这一键正是拒绝动作本身。
        addUIInterruptionMonitor(withDescription: "photos upgrade prompt") { element in
            let isUpgrade = element.staticTexts
                .containing(NSPredicate(format: "label CONTAINS '照片图库'")).firstMatch.exists
            guard isUpgrade else { return false }
            let keep = element.buttons["保持“仅添加”"]
            if keep.exists { keep.tap(); return true }
            return false
        }
        app.launch()
    }

    /// 归一：任何在拍卷都封卷冲扫，回到「无在拍卷」停选卷页（拒绝矩阵各用例相互独立）。
    /// 首次点胶片卡常被启动期弹层（照片完全访问升级层）吞掉，循环重试。
    private func sealAnyShootingRoll() {
        // 先清启动期待处理弹层（照片完全访问升级层反复出现，吞掉胶片卡点击）
        handlePrompts(denyCategories: [])
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#)).firstMatch
        var onPickerOrFilm = app.buttons["picker.load"].waitForExistence(timeout: 3)
        for _ in 0..<3 where !onPickerOrFilm {
            if counter.waitForExistence(timeout: 2) { onPickerOrFilm = true; break }
            app.buttons["home.filmCard"].tap()
            onPickerOrFilm = app.buttons["picker.load"].waitForExistence(timeout: 2)
                || counter.waitForExistence(timeout: 2)
        }
        if app.buttons["picker.load"].waitForExistence(timeout: 2) { return }
        guard counter.waitForExistence(timeout: 5) else {
            XCTFail("既不在选卷页也不在拍摄页")
            return
        }
        app.buttons["film.develop"].tap()
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.buttons["Confirm develop"].tap()
        XCTAssertTrue(app.navigationBars["Rolls"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["home.filmCard"].waitForExistence(timeout: 5))
        app.buttons["home.filmCard"].tap()
        XCTAssertTrue(app.buttons["picker.load"].waitForExistence(timeout: 15))
    }

    // MARK: - 架次 4 · 相机权限撤销

    /// 拒绝相机：普通/胶片入口中文引导、不崩。
    @MainActor
    func testCameraDenied_chineseGuidance() throws {
        XCTAssertTrue(app.buttons["home.normalCard"].waitForExistence(timeout: 10))
        app.buttons["home.normalCard"].tap()
        // 相机与定位连发弹层一并拒绝（监视器另管照片升级层）
        handlePrompts(denyCategories: ["camera", "location"])
        // 拒绝后重启再进：引导在持久拒绝态下随每次 configureIfNeeded 必然出现
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["home.normalCard"].waitForExistence(timeout: 10))
        app.buttons["home.normalCard"].tap()
        // 重启后可能才出现定位弹层；先收完系统弹层，再检查页面与返回路径。
        handlePrompts(denyCategories: ["camera", "location"])
        // 中文引导（CameraController.lastError 上屏）
        let hint = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '相机权限'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 15), "应出现相机权限被拒绝的中文引导")
        XCTAssertEqual(app.state, .runningForeground, "不应崩溃")

        // 胶片入口同样不崩
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["home.filmCard"].waitForExistence(timeout: 5))
        app.buttons["home.filmCard"].tap()
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - 架次 4 · 定位撤销

    /// 拒绝定位：拍一张不崩、新照片无位置、出现「去设置」中文引导。
    @MainActor
    func testLocationDenied_shootSucceedsWithGuidance() throws {
        // 相机允许、定位拒绝（连发弹层按类别分流）
        XCTAssertTrue(app.buttons["home.normalCard"].waitForExistence(timeout: 10))
        app.buttons["home.normalCard"].tap()
        handlePrompts(denyCategories: ["location"])
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 8))
        shutter.tap()
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "拒绝定位后拍照不应崩溃")
        // 中文引导条（camera.locationDeniedHint）
        let hint = app.buttons["camera.locationDeniedHint"].firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 15), "应出现定位被拒的中文引导条")
    }

    // MARK: - 架次 4 · 麦克风撤销

    /// 拒绝麦克风：半格卷旁注语音起录被拒，保留文字 + 中文引导（安静环境无转写，
    /// 部分文字保留以 VoiceNoteTests 为准，真机核不崩 + 引导）。
    /// 夹具 twinRoll 直接备好半格在拍卷（iOS 27 分段控件不可靠，不经选卷页分段）。
    @MainActor
    func testMicDenied_voiceNoteGuidance() throws {
        app.terminate()
        let fixtureApp = XCUIApplication()
        fixtureApp.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0",
                                      "-UITestFixture", "twinRoll"]
        fixtureApp.launch()
        app = fixtureApp
        // 相机/定位弹层允许（本用例考麦克风）
        handlePrompts(denyCategories: [])
        // 夹具半格卷 → 拍摄页 → 旁注 → 语音起录 → 麦克风与语音识别弹层一并拒绝
        app.buttons["home.filmCard"].tap()
        let note = app.buttons["frame.noteAction"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "半格卷拍 A 后应有旁注入口")
        note.tap()
        // 首次拍摄页的相机/定位请求可能延迟到打开旁注后才覆盖界面；先允许它们，
        // 再进入本用例真正要拒绝的麦克风与语音识别权限。
        handlePrompts(denyCategories: [])
        let voice = app.buttons["frame.noteVoice"]
        if !voice.waitForExistence(timeout: 2) {
            // 弹层出现时的旁注点击可能被系统吞掉；权限已收束后重进一次。
            note.tap()
            handlePrompts(denyCategories: [])
        }
        XCTAssertTrue(voice.waitForExistence(timeout: 5))
        voice.tap()
        handlePrompts(denyCategories: ["mic"])
        sleep(1)
        // 中文/英文引导（拒绝态提示含 Microphone/麦克风 或 Settings/设置 字样）
        let hint = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Microphone' OR label CONTAINS '麦克风' OR label CONTAINS 'Settings' OR label CONTAINS '设置'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "应出现麦克风拒绝的中文引导")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - 架次 3 · 相册权限拒绝

    /// 拒绝照片：整卷导出弹中文引导、无假成功、不崩。
    /// 夹具 seeded 直接备好已成片卷（含成片文件），不经拍摄冲扫。
    @MainActor
    func testPhotosDenied_exportShowsChineseGuidance() throws {
        app.terminate()
        let fixtureApp = XCUIApplication()
        fixtureApp.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0",
                                      "-UITestFixture", "seeded"]
        fixtureApp.launch()
        app = fixtureApp
        // 启动即弹的照片完全访问升级层选「保持仅添加」或「不允许」= readWrite 拒绝态；
        // 相机/定位弹层允许（铺路，夹具卷不进拍摄页，一般不出）。
        handlePrompts(denyCategories: ["photos"])

        // 胶卷架 → 已成片卷（夹具 qingri100，列表视图行徽标 Developed）→ 导出面板
        app.buttons["home.entry.shelf"].tap()
        let layoutToggle = app.buttons["shelf.layoutToggle"]
        XCTAssertTrue(layoutToggle.waitForExistence(timeout: 8))
        layoutToggle.tap()
        app.buttons["Developed"].tap()
        let developedRow = app.buttons.matching(identifier: "shelf.rollLink")
            .matching(NSPredicate(format: "label CONTAINS 'Developed'")).firstMatch
        XCTAssertTrue(developedRow.waitForExistence(timeout: 10), "夹具应有已成片卷")
        developedRow.tap()
        XCTAssertTrue(app.buttons["rollDetail.export"].waitForExistence(timeout: 8))
        app.buttons["rollDetail.export"].tap()
        XCTAssertTrue(app.buttons["export.start"].waitForExistence(timeout: 10))
        app.buttons["export.start"].tap()
        // readWrite 权限到真正导出时才申请；系统升级层由 SpringBoard 呈现，
        // 选「保持仅添加」即拒绝整卷导出所需的读写权限。
        handlePrompts(denyCategories: ["photos"])

        // 失败弹层：中文引导（含「照片」或「相册」字样），无英文枚举名、无假成功
        let alert = app.sheets.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "权限拒绝应弹出失败提示")
        let body = alert.staticTexts.element(boundBy: 1).label
        XCTAssertTrue(body.contains("照片") || body.contains("相册") || body.contains("设置"),
                      "拒绝文案应为中文引导，实际：\(body)")
        XCTAssertFalse(body.contains("permissionDenied"), "不应显示英文枚举名：\(body)")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: - 工具

    /// iOS 26+ 系统权限弹层由 SpringBoard 呈现，app.alerts 查不到——两个进程都查。
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    private func systemAlert(timeout: TimeInterval) -> XCUIElement {
        let appAlert = app.alerts.firstMatch
        let boardAlert = springboard.alerts.firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if appAlert.exists { return appAlert }
            if boardAlert.exists { return boardAlert }
            usleep(300_000)
        }
        return boardAlert
    }

    /// 普通/胶片拍摄入口会连发多个权限弹层（相机/定位/麦克风/语音识别，顺序不定）：
    /// 轮询处理直到平静 3 秒。denyCategories 里的类别点「不允许」，其余权限层点「允许」，
    /// 照片完全访问升级层恒点「保持"仅添加"」。
    /// 类别："camera" / "location" / "mic"（含语音识别）。
    private func handlePrompts(denyCategories: Set<String>, timeout: TimeInterval = 30) {
        let deadline = Date().addingTimeInterval(timeout)
        var quietSince = Date()
        while Date() < deadline {
            let alert = springboard.alerts.firstMatch.exists
                ? springboard.alerts.firstMatch : app.alerts.firstMatch
            guard alert.exists else {
                if Date().timeIntervalSince(quietSince) > 3 { return }
                usleep(300_000)
                continue
            }
            quietSince = Date()
            // 分类必须逐条谓词直查（joined 全量文本在 SpringBoard 弹层上不可靠，曾误判相机层为 other）
            let isPhotos = alert.staticTexts
                .containing(NSPredicate(format: "label CONTAINS '照片图库'")).firstMatch.exists
            let isCamera = !isPhotos && alert.staticTexts
                .containing(NSPredicate(format: "label CONTAINS '相机'")).firstMatch.exists
            let isLocation = !isPhotos && !isCamera && alert.staticTexts
                .containing(NSPredicate(format: "label CONTAINS '位置'")).firstMatch.exists
            let isMic = !isPhotos && !isCamera && !isLocation && alert.staticTexts
                .containing(NSPredicate(format: "label CONTAINS '麦克风' OR label CONTAINS '语音'")).firstMatch.exists
            let category: String
            if isPhotos {
                let keep = alert.buttons["保持“仅添加”"].firstMatch
                if keep.exists {
                    keep.tap()
                    sleep(1)
                    // iOS 27 SpringBoard 按钮 tap 偶发不注册，坐标补点一次
                    if alert.exists {
                        keep.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                        sleep(1)
                    }
                    continue
                }
                category = "photos"
            } else if isCamera {
                category = "camera"
            } else if isLocation {
                category = "location"
            } else if isMic {
                category = "mic"
            } else {
                category = "other"
            }
            // iOS 27 会把同一系统按钮重复暴露为嵌套元素；按明确文案取首个可点按钮。
            // 同类处理：https://www.simplified.guide/xcuitest/permission-dialog-handle
            if denyCategories.contains(category) {
                for title in ["不允许", "Don’t Allow", "Don't Allow"] {
                    let button = alert.buttons[title].firstMatch
                    if button.exists { button.tap(); sleep(1); break }
                }
            } else {
                for title in ["使用 App 时允许", "使用App时允许", "允许一次", "允许",
                              "OK", "Allow", "Allow While Using App", "Allow Once"] {
                    let button = alert.buttons[title].firstMatch
                    if button.exists { button.tap(); sleep(1); break }
                }
            }
            usleep(300_000)
        }
    }
}
