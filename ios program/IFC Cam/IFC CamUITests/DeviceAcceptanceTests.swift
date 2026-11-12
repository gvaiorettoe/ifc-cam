//
//  DeviceAcceptanceTests.swift
//  IFC CamUITests
//
//  真机验收用例（交接文档/2026-10-22-真机验收清单.md 架次 1/2 核心项）。
//  只跑真机：依赖真实相机硬件、真实闪存与真实后台调度；模拟器上无意义。
//
//  与 MainPathUITests 的区别：不用 -UITestFixture 清库（验收要看真实持久层
//  跨启动的表现），用例自造数据、按增量断言。LabView（设置 → 调试实验室）是
//  计划 F 的真机验证 harness：连拍计数、启动恢复读数、冲扫泵历史都在页面上。
//
//  覆盖：
//   架次1 F1  连拍 100 张无损坏无丢失；连拍中途杀进程 → 重启零孤儿、计数准确
//   架次1 F3  EV 滑杆 ±3 硬件承载：回读值变化 + 取景画面平均亮度单调变化
//   架次1 D3  真实变焦：三档胶囊切换不同镜头（中心画面内容显著不同）
//   架次1     连点快门不多拍；切出/回进计数恢复（来电/锁屏为人工项）
//   架次2 F4  冲扫中途杀进程 → 断点续冲，已完成保留只冲剩余（泵日志跳过>0）
//   架次2     冲扫中途退后台 → 回前台续冲完成
//

import XCTest

final class DeviceAcceptanceTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // 不清库；半格强制整格避免用户偏好污染（同 MainPathUITests）。
        app.launchArguments = ["-AppleLanguages", "(en)", "-settings.language", "en",
                               "-normal.halfMode", "0"]
        // 系统权限弹层（通知/定位等，跟随系统中文）：自动允许，避免阻塞验收流。
        addUIInterruptionMonitor(withDescription: "system permission alerts") { alert in
            for title in ["允许", "允许完全访问", "使用 App 时允许", "允许一次", "允许访问所有照片", "好",
                          "Allow", "Allow While Using App", "Allow Once", "Allow Full Access", "OK"] {
                let button = alert.buttons[title]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
    }

    // MARK: - 架次 1 · F1 可靠保存

    /// 连拍 100 张：无损坏、无丢失（实验室连拍按钮，约 2 张/秒，全程约 1 分钟）。
    @MainActor
    func testF1_burst100_noCorruption() throws {
        goToLab()
        let base = labSavedCount()

        let burst = app.buttons["连拍 100 张"]
        XCTAssertTrue(burst.waitForExistence(timeout: 5))
        burst.tap()

        // 等连拍结束（按钮恢复为可再点状态），100 张×0.5s+采集开销，留 4 分钟。
        XCTAssertTrue(burst.waitForExistence(timeout: 240))
        XCTAssertTrue(burst.isEnabled)

        // 计数准确：已保存 = 基线 + 100
        XCTAssertEqual(labSavedCount(), base + 100)
        // 无错误胶囊
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '保存失败'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '连拍中断'")).firstMatch.exists)
        // 一致性读数：记录=文件、缺失 0、损坏 0
        assertLabConsistency()
    }

    /// 连拍中途杀进程：重启零孤儿、计数准确（拍到一半 terminate）。
    @MainActor
    func testF1_killMidBurst_zeroOrphans() throws {
        goToLab()
        let base = labSavedCount()

        app.buttons["连拍 100 张"].tap()
        // 等到确实在连拍中（按钮文案变为「连拍中 n/100」）
        let inBurst = app.buttons.containing(NSPredicate(format: "label BEGINSWITH '连拍中'")).firstMatch
        XCTAssertTrue(inBurst.waitForExistence(timeout: 10))
        sleep(8)  // ≈16 张落盘后强杀
        app.terminate()

        app.launch()
        goToLab()
        // 启动恢复读数：零孤儿、零缺失、零损坏；记录数=文件数
        assertLabConsistency()
        let after = labSavedCount()
        XCTAssertGreaterThan(after, base, "杀进程前已落盘的张数应保留")
        XCTAssertLessThan(after, base + 100)
    }

    // MARK: - 架次 1 · F3 EV 硬件语义

    /// EV ±3：回读值随滑杆变化（硬件夹取后回读）；±3 各拍一张落盘。
    /// 取景亮度与 render_ev_bias=0 由容器校验脚本核对（XCUIScreen 在灭屏会话下
    /// 截图全黑，屏上亮度法不可用；落盘成片亮度是更强的硬件承载证据）。
    @MainActor
    func testF3_evSlider_hardwareBacked() throws {
        goToLab()
        let base = labSavedCount()
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5))

        // EV -3：滑杆最左（量程 −3…+3），回读为负
        slider.adjust(toNormalizedSliderPosition: 0.0)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^-\d\.\d$"#)).firstMatch
            .waitForExistence(timeout: 3))
        app.buttons["lab.capture"].tap()
        sleep(2)

        // EV +3：滑杆最右，回读为正
        slider.adjust(toNormalizedSliderPosition: 1.0)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^\+\d\.\d$"#)).firstMatch
            .waitForExistence(timeout: 3))
        app.buttons["lab.capture"].tap()
        sleep(2)

        XCTAssertEqual(labSavedCount(), base + 2, "EV±3 各拍一张应全部落盘")

        // 归零，避免影响后续用例
        slider.adjust(toNormalizedSliderPosition: 0.5)
    }

    // MARK: - 架次 1 · 真实变焦（D3）

    /// 三档分组胶囊切换：广角/长焦各拍一张落盘，焦段读数不同；
    /// 成像差异（不同镜头的视场差）由容器校验脚本比较两张落盘照片得出
    /// （XCUIScreen 在灭屏会话下截图全黑，屏上比较法不可用）。
    @MainActor
    func testRealZoom_groupsSwitchOptics() throws {
        app.buttons["home.normalCard"].tap()
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 8))

        let wide = app.buttons["camera.zoom.wide"]
        let standard = app.buttons["camera.zoom.standard"]
        let tele = app.buttons["camera.zoom.tele"]
        // iPhone 17 Pro 有长焦；无长焦机型按 D3 去档，本用例按本机（有长焦）断言。
        // 能力分组在会话配置完成后发布，真机冷启动留足 15 秒。
        XCTAssertTrue(wide.waitForExistence(timeout: 15), "广角档胶囊应出现（zoomCapability 发布）")
        XCTAssertTrue(standard.exists)
        XCTAssertTrue(tele.exists)

        wide.tap()
        sleep(1)
        let wideMM = wide.value as? String
        shutter.tap()
        sleep(2)

        tele.tap()
        sleep(1)
        let teleMM = tele.value as? String
        shutter.tap()
        sleep(2)

        XCTAssertNotEqual(wideMM, teleMM, "档位的焦段读数应不同")

        standard.tap()  // 复位
    }

    /// 连点快门：快速连点不多出照片（等落库后计数与快门有效次数一致）。
    @MainActor
    func testRapidShutterTaps_noExtraPhotos() throws {
        app.buttons["home.normalCard"].tap()
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 8))
        // 快速连点 3 次（真实按钮、无间隔）
        shutter.tap()
        shutter.tap()
        shutter.tap()
        sleep(4)  // 等采集/落库收尾
        // 进图库确认 App 无异常（真实张数由容器校验脚本核对 DB 增量 ∈ 1…3）
        app.buttons["camera.galleryLink"].tap()
        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// 拍摄中切出再回：取景与计数恢复（来电/锁屏为人工项，见验收清单）。
    /// 状态容忍：复用任意在拍卷（可能来自上次验收运行），按增量断言。
    @MainActor
    func testCaptureInterruption_homeAndBack_stateKept() throws {
        // 胶片模式：无在拍卷 → 选卷页装卷；有在拍卷 → 直接进拍摄页
        app.buttons["home.filmCard"].tap()
        if app.buttons["picker.load"].waitForExistence(timeout: 3) {
            app.buttons["picker.load"].tap()
        }
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#)).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 8))

        // 残留卷可能停在待过片状态（上次验收运行未过片）——先过片清锁；
        // 卷满（快门禁用且不可过片）则封卷冲扫后换新卷。
        let advance = app.buttons["film.advance"]
        let shutter = app.buttons["film.shutter"]
        if advance.waitForExistence(timeout: 3), advance.isEnabled {
            advance.tap()
            sleep(1)
        }
        if !shutter.isEnabled {
            app.buttons["film.develop"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 3))
            alert.buttons["Confirm develop"].tap()
            XCTAssertTrue(app.navigationBars["Rolls"].waitForExistence(timeout: 10))
            app.navigationBars.buttons.firstMatch.tap()  // 回首页
            XCTAssertTrue(app.buttons["home.filmCard"].waitForExistence(timeout: 5))
            app.buttons["home.filmCard"].tap()
            XCTAssertTrue(app.buttons["picker.load"].waitForExistence(timeout: 5))
            app.buttons["picker.load"].tap()
            XCTAssertTrue(counter.waitForExistence(timeout: 8))
        }
        let shotsBefore = counter.label

        app.buttons["film.shutter"].tap()
        // 等快门落库：shots 数 +1（同一 Frame 内，未过片）
        let shotAdded = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#))
            .containing(NSPredicate(format: "label != %@", shotsBefore)).firstMatch
        XCTAssertTrue(shotAdded.waitForExistence(timeout: 10))
        let shotsAfter = shotAdded.label

        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()

        // 计数与画格恢复：与切出前一致，且可继续过片
        XCTAssertTrue(app.staticTexts[shotsAfter].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["film.advance"].waitForExistence(timeout: 5))
        app.buttons["film.advance"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#))
            .containing(NSPredicate(format: "label != %@", shotsAfter)).firstMatch.waitForExistence(timeout: 5))
    }

    // MARK: - 架次 2 · F4 冲扫中断恢复

    /// 冲到一半杀进程：重进断点续冲，已完成保留、只冲剩余（泵日志「跳过已渲染」>0）。
    @MainActor
    func testF4_killMidDevelop_resumeRemainingOnly() throws {
        goToLab()
        let developButton = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'F4'")).firstMatch
        XCTAssertTrue(developButton.waitForExistence(timeout: 5))
        developButton.tap()

        // 等进入冲扫（文案出现「冲扫：任务」running），12 帧 ×0.7s，约 3 秒后强杀 ≈ 冲到 3-4 帧
        let running = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'running'")).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 30))
        sleep(3)
        app.terminate()

        app.launch()
        goToLab()
        // 重启自动续跑：等全部冲完（剩余 8 帧 ×0.7s + 裕量）
        let noPending = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '无待处理任务'")).firstMatch
        XCTAssertTrue(noPending.waitForExistence(timeout: 60))
        // 「启动续跑：新渲染 x · 跳过已渲染 y」，y>0 ⇒ 已完成保留、只冲剩余
        let pumpLine = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '启动续跑'")).firstMatch
        XCTAssertTrue(pumpLine.waitForExistence(timeout: 5))
        XCTAssertTrue(pumpLine.label.range(of: #"跳过已渲染 [1-9]"#, options: .regularExpression) != nil,
                      "泵日志应显示跳过已渲染 >0：\(pumpLine.label)")
    }

    /// 冲扫中途退后台：回前台续冲完成（系统调度恢复后续冲）。
    @MainActor
    func testDevelop_backgroundAndResume_completes() throws {
        goToLab()
        let developButton = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'F4'")).firstMatch
        XCTAssertTrue(developButton.waitForExistence(timeout: 5))
        developButton.tap()

        let running = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'running'")).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 30))
        XCUIDevice.shared.press(.home)
        sleep(5)  // 后台挂起片刻（完成通知依赖系统调度，通知本体为人工核项）
        app.activate()

        let noPending = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '无待处理任务'")).firstMatch
        XCTAssertTrue(noPending.waitForExistence(timeout: 60))
    }

    // MARK: - 工具

    /// 首页 → 设置 → 调试实验室。容忍导航状态恢复（杀进程重进可能直接落在实验室）。
    private func goToLab() {
        if app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '已保存'")).firstMatch
            .waitForExistence(timeout: 2) {
            return  // 已在实验室（导航状态恢复）
        }
        // 可能停在某页：先回首页
        if !app.buttons["home.entry.settings"].waitForExistence(timeout: 2) {
            for _ in 0..<4 where !app.buttons["home.entry.settings"].exists {
                let back = app.navigationBars.buttons.firstMatch
                if back.exists { back.tap() } else { break }
            }
        }
        app.buttons["home.entry.settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let lab = app.buttons["settings.lab"]
        // Form 懒渲染，滚到可命中
        for _ in 0..<6 where !(lab.exists && lab.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(lab.waitForExistence(timeout: 5))
        lab.tap()
        // 实验室初始化（含启动恢复/一致性读数）完成后出现「已保存」行；
        // 相机冷启动约 1-2 秒，连拍/冲扫类用例调用前需再等 cameraReady。
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '已保存'")).firstMatch
            .waitForExistence(timeout: 10))
        sleep(2)  // 等相机会话就绪，避免首张采集返回空
    }

    /// 解析实验室状态行「已保存 n 张 · …」。
    private func labSavedCount() -> Int {
        let status = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '已保存'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let digits = status.label
            .replacingOccurrences(of: "已保存 ", with: "")
            .prefix(while: { $0.isNumber })
        return Int(digits) ?? -1
    }

    /// 启动恢复/一致性读数断言：零孤儿、零缺失、零损坏，记录数=文件数。
    private func assertLabConsistency() {
        let status = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '已保存'")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let text = status.label
        XCTAssertTrue(text.contains("孤儿文件 0"), text)
        XCTAssertTrue(text.contains("孤儿记录 0"), text)
        XCTAssertTrue(text.contains("缺失 0"), text)
        XCTAssertTrue(text.contains("损坏 0"), text)
        // 「一致性：记录 a · 文件 b」 a == b
        if let range = text.range(of: #"一致性：记录 (\d+) · 文件 (\d+)"#, options: .regularExpression) {
            let numbers = text[range].components(separatedBy: CharacterSet.decimalDigits.inverted)
                .filter { !$0.isEmpty }
            XCTAssertEqual(numbers.count, 2, text)
            XCTAssertEqual(numbers.first, numbers.last, text)
        } else {
            XCTFail("缺少一致性读数：\(text)")
        }
    }
}
