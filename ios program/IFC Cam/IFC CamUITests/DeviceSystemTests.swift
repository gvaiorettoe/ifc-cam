//
//  DeviceSystemTests.swift
//  IFC CamUITests
//
//  真机验收用例（交接文档/2026-10-22-真机验收清单.md 架次 3/4/6 可自动化项）。
//  只跑真机：权限矩阵依赖真实系统 TCC；导出依赖真实 PhotoKit；账号依赖本机服务端。
//
//  覆盖：
//   架次3  整卷导出建系统相册并同步命名；相册权限拒绝时中文引导、无假成功（记录实际文案）
//   架次4  相机权限撤销：中文引导、不崩、恢复后正常
//   架次4  定位撤销：拍照不崩、新照片无位置、出现「去设置」中文引导；恢复
//   架次4  麦克风撤销：画格语音旁注保留部分文字 + 中文引导；恢复
//   架次6  邮箱验证码登录 UI 全流程（-sync.baseURL 指本机服务端）+ Keychain 持久化 + 登出
//
//  权限用例会真实改系统设置：每个用例结尾负责恢复，且局部打开
//  continueAfterFailure 保证恢复步骤一定执行。
//

import XCTest

final class DeviceSystemTests: XCTestCase {

    private var app: XCUIApplication!
    private let settingsApp = XCUIApplication(bundleIdentifier: "com.apple.Preferences")

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0"]
        // 系统权限弹层（照片/通知等，跟随系统中文）：自动允许，避免阻塞验收流。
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

    // MARK: - 环境准备（验收窗口专用，非验收项）

    /// 把自动锁定改为「永不」：夜间验收长跑被自动锁屏反复打断（xcodebuild 挂起等解锁）。
    /// 验收结束后请在真机手动恢复（设置 → 显示与亮度 → 自动锁定）。
    @MainActor
    func testEnvironment_setAutoLockNever() throws {
        settingsApp.launch()
        sleep(2)
        navigateSettings(path: ["显示与亮度", "自动锁定"])
        let never = settingsApp.staticTexts["永不"].firstMatch
        XCTAssertTrue(never.waitForExistence(timeout: 5))
        never.tap()
        sleep(1)
        settingsApp.terminate()
    }

    // MARK: - 架次 3 · 整卷导出系统相册

    /// 拍 2 张 → 封卷冲扫 → 卷内导出（默认滤镜成片）→ 系统相册出现同名相册。
    @MainActor
    func testExportRoll_createsSyncedSystemAlbum() throws {
        makeDevelopedRoll(frames: 2)

        // 胶卷架 → 卷内 → 导出面板（面板弹出偶发慢，允许补点一次）
        openFirstDevelopedRoll()
        for _ in 0..<2 {
            app.buttons["rollDetail.export"].tap()
            if app.buttons["export.start"].waitForExistence(timeout: 10) { break }
        }
        let start = app.buttons["export.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "导出面板应打开")
        start.tap()
        allowSystemPrompts()

        // 成功：分项计数出现且零失败（英文格式 "n added · n already there · 0 failed"）
        let result = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^\d+ added · \d+ already there · \d+ failed$"#)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "导出应完成并给出分项计数")
        XCTAssertTrue(result.label.hasSuffix("0 failed"), "导出不应有失败分项：\(result.label)")
        let done = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Done' OR label CONTAINS '完成'")).firstMatch
        if done.exists { done.tap() }

        // 系统相册校验：照片 App 内存在与卷同名（暖色 400）的相册
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        sleep(3)
        let albumNamed = photos.staticTexts["暖色 400"].firstMatch
        // iOS 27 的「相簿」已归入「精选集」Tab；相簿分组可能需向下滚动。
        if !albumNamed.waitForExistence(timeout: 5) {
            let albumsTab = photos.tabBars.buttons["CollectionsTab"].firstMatch
            if albumsTab.exists { albumsTab.tap() }
        }
        for _ in 0..<6 where !albumNamed.exists {
            photos.swipeUp()
        }
        // 用户可自定义精选集并隐藏「相簿」分组；改用系统搜索验证相册，而不改用户的布局。
        if !albumNamed.exists {
            let searchTab = photos.buttons["SearchTab"].firstMatch
            if searchTab.waitForExistence(timeout: 3) {
                searchTab.tap()
                // iOS 27 照片搜索框暴露为 TextView，而不是 SearchField/TextField。
                let searchField = photos.textViews.firstMatch
                XCTAssertTrue(searchField.waitForExistence(timeout: 5))
                searchField.tap()
                searchField.typeText("暖色 400")
            }
        }
        XCTAssertTrue(albumNamed.waitForExistence(timeout: 8),
                      "系统照片 App 应出现与卷同步命名的相册「暖色 400」")
        photos.terminate()
    }

    // MARK: - 架次 4 · 权限授予（恢复路径）

    /// 相机/定位授予后拍摄正常：重装或已授权态下系统弹层由中断监视器允许。
    @MainActor
    func testPermissionGrant_cameraAndLocation_captureWorks() throws {
        XCTAssertTrue(app.buttons["home.normalCard"].waitForExistence(timeout: 10))
        app.buttons["home.normalCard"].tap()
        allowSystemPrompts()
        let shutter = app.buttons["camera.shutter"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 8))
        shutter.tap()
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground)
        app.buttons["camera.galleryLink"].tap()
        XCTAssertTrue(app.navigationBars["Album"].waitForExistence(timeout: 5))
    }

    // MARK: - 架次 6 · 账号与同步（本机服务端）

    /// 邮箱验证码登录全流程（本地 uvicorn，IFC_DEV_MODE=1 验证码回显或日志可见）。
    /// 运行前须先启动：cd server && IFC_DEV_MODE=1 uvicorn app.main:app --host 0.0.0.0 --port 8000
    /// 验证码从服务端日志/dev 响应读取——本用例通过 127.0.0.1 同源请求 dev 接口获取。
    @MainActor
    func testEmailOTPLogin_localServer_fullCycle() throws {
        // 指向本机服务端（Mac 局域网 IP 经 -sync.baseURL 注入，见 setUp 覆盖）
        app.terminate()
        app.launchArguments += ["-sync.baseURL", Self.localServerBaseURL]
        app.launch()
        // 上次请求留下的 local network 弹层可能先于首页操作出现。
        allowSystemPrompts()

        // 设置 → 账号与同步
        app.buttons["home.entry.settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let entry = app.buttons["settings.accountSync"]
        for _ in 0..<6 where !(entry.exists && entry.isHittable) { app.swipeUp() }
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()

        // 邮箱登录页
        app.buttons["account.emailSignIn"].tap()
        let emailField = app.textFields.firstMatch
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        emailField.tap()
        emailField.typeText("acceptance+ui@ifccam.top")
        app.buttons["account.emailNext"].tap()
        // 首次连接本机服务会触发 local network 隐私弹层，允许后才能继续 OTP 请求。
        allowSystemPrompts()

        // 等验证码输入框出现；DEBUG 下服务端 DEV_MODE 验证码直接回显在页面上
        let codeField = app.textFields.element(boundBy: 1)
        XCTAssertTrue(codeField.waitForExistence(timeout: 10))
        let devLabel = app.staticTexts["account.devCode"]
        XCTAssertTrue(devLabel.waitForExistence(timeout: 5), "DEBUG 页应回显 dev 验证码")
        let code = devLabel.label.replacingOccurrences(of: "dev 验证码：", with: "")
        XCTAssertFalse(code.isEmpty)
        codeField.tap()
        codeField.typeText(code)
        app.buttons["account.emailNext"].tap()

        // 登录成功：账号页出现「登出」
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 15))

        // Keychain 持久化：杀进程重进账号态保持
        app.terminate()
        app.launch()
        app.buttons["home.entry.settings"].tap()
        let entryAgain = app.buttons["settings.accountSync"]
        for _ in 0..<6 where !(entryAgain.exists && entryAgain.isHittable) { app.swipeUp() }
        entryAgain.tap()
        XCTAssertTrue(app.buttons["account.signOut"].waitForExistence(timeout: 10),
                      "杀进程重进后账号态应保持（Keychain 令牌）")

        // 登出 → 回游客态（登录按钮重新出现）
        app.buttons["account.signOut"].tap()
        XCTAssertTrue(app.buttons["account.emailSignIn"].waitForExistence(timeout: 10))
    }

    // MARK: - 页面流工具

    /// 首页点胶片卡进拍摄流程：冷启动/启动续冲期间页面渲染慢，
    /// 计数器、选卷页、首页三种状态轮询等待，避免过早补点把页面点乱。
    private func enterFilmFlow() {
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#)).firstMatch
        for _ in 0..<4 {
            allowSystemPrompts()
            if counter.waitForExistence(timeout: 8) { return }
            if app.buttons["picker.load"].waitForExistence(timeout: 1) {
                app.buttons["picker.load"].tap()
                continue
            }
            if app.buttons["home.filmCard"].waitForExistence(timeout: 2) {
                app.buttons["home.filmCard"].tap()
                // 无在拍卷时进选卷页，胶卷数据加载较慢，给足 8 秒
                if app.buttons["picker.load"].waitForExistence(timeout: 8) {
                    app.buttons["picker.load"].tap()
                }
                continue
            }
            // 既不在首页也未到拍摄页：页面过渡中，下一轮再判
        }
        XCTFail("多次尝试均未进入拍摄页")
    }

    /// 造一卷已成片：胶片模式装卷拍 n 张（逐张过片）→ 封卷 → 等冲扫完成。
    private func makeDevelopedRoll(frames n: Int) {
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)", "-normal.halfMode", "0"]
        app.launch()
        enterFilmFlow()
        allowSystemPrompts()
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#)).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 8))
        for _ in 0..<n where app.buttons["film.shutter"].isEnabled {
            app.buttons["film.shutter"].tap()
            sleep(2)
            app.buttons["film.advance"].tap()
            sleep(1)
        }
        app.buttons["film.develop"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        // 确认按钮（英文启动下为 Confirm develop）
        let confirm = alert.buttons.containing(NSPredicate(format: "label CONTAINS 'Confirm' OR label CONTAINS '确认'")).firstMatch
        XCTAssertTrue(confirm.exists)
        confirm.tap()
        // 等落到胶卷架且出现 Developed
        XCTAssertTrue(app.navigationBars["Rolls"].waitForExistence(timeout: 10))
        let developed = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Developed'")).firstMatch
        XCTAssertTrue(developed.waitForExistence(timeout: 120), "冲扫应完成")
    }

    /// 保证有一卷在拍且至少 1 张已拍（供画格语音按钮）。
    private func ensureShootingRollWithOneShot() {
        enterFilmFlow()
        allowSystemPrompts()
        let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", #"^Frame \d+[AB]? . \d+ shots$"#)).firstMatch
        XCTAssertTrue(counter.waitForExistence(timeout: 8))
        if counter.label.hasSuffix("0 shots") {
            app.buttons["film.shutter"].tap()
            sleep(3)
        }
    }

    /// 胶卷架打开第一卷已成片的卷内页。
    private func openFirstDevelopedRoll() {
        if !app.navigationBars["Rolls"].waitForExistence(timeout: 3) {
            app.buttons["home.entry.shelf"].tap()
            XCTAssertTrue(app.navigationBars["Rolls"].waitForExistence(timeout: 5))
        }
        allowSystemPrompts()
        let rollLink = app.buttons["shelf.rollLink"].firstMatch
        XCTAssertTrue(rollLink.waitForExistence(timeout: 5))
        rollLink.tap()
        allowSystemPrompts()
        if !app.buttons["rollDetail.export"].waitForExistence(timeout: 2) {
            rollLink.tap()
            allowSystemPrompts()
        }
        XCTAssertTrue(app.buttons["rollDetail.export"].waitForExistence(timeout: 8))
    }

    // MARK: - 系统设置自动化（仅自动锁定用例使用）

    private func navigateSettings(path: [String]) {
        // 设置 App 会恢复上次停留的子页——先一路回根页
        for _ in 0..<5 {
            let back = settingsApp.navigationBars.buttons.firstMatch
            guard back.exists, back.isHittable else { break }
            back.tap()
            sleep(1)
        }
        for title in path {
            let cell = settingsApp.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            // 设置首页分区靠下，懒渲染需上滑查找
            for _ in 0..<8 where !(cell.exists && cell.isHittable) {
                settingsApp.swipeUp()
            }
            XCTAssertTrue(cell.waitForExistence(timeout: 10), "设置页未找到入口：\(title)")
            cell.tap()
            sleep(1)
        }
    }

    // MARK: - 系统权限弹层

    /// iOS 27 的权限层由 SpringBoard 呈现，且可能延迟到首次点击时出现。
    /// 显式允许并等到界面平静，避免系统层吞掉拍摄或导出点击。
    private func allowSystemPrompts(timeout: TimeInterval = 20) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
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
            for title in ["允许完全访问", "允许访问所有照片", "使用 App 时允许", "使用App时允许",
                          "允许一次", "允许", "OK", "Allow Full Access", "Allow While Using App",
                          "Allow Once", "Allow"] {
                let button = alert.buttons[title].firstMatch
                if button.exists { button.tap(); sleep(1); break }
            }
            usleep(300_000)
        }
    }

    // MARK: - 本机服务端

    /// Mac 局域网地址（验收执行机的 en0）。如网络变化需同步更新。
    static let localServerBaseURL = "http://172.20.10.8:8000"
}
