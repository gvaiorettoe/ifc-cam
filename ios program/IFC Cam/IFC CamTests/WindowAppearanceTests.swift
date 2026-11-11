//
//  WindowAppearanceTests.swift
//  IFC CamTests
//
//  主题套到窗口的映射，以及黑底页状态栏只在页面显示期间要浅色字。
//

import SwiftUI
import Testing
import UIKit
@testable import IFC_Cam

@Suite("窗口主题与黑底页状态栏")
@MainActor
struct WindowAppearanceTests {

    @Test("主题映射：浅色 / 深色 / 跟随系统")
    func themeMapsToWindowStyle() {
        #expect(WindowInterfaceStyle.style(for: .light) == .light)
        #expect(WindowInterfaceStyle.style(for: .dark) == .dark)
        #expect(WindowInterfaceStyle.style(for: nil) == .unspecified)
    }

    @Test("黑底页显示时状态栏浅色字，开始离开就交还默认")
    func lightStatusBarOnlyWhileOnScreen() {
        let controller = LightStatusBar.Controller()
        controller.loadViewIfNeeded()
        #expect(controller.preferredStatusBarStyle == .default)
        controller.viewDidAppear(false)
        #expect(controller.preferredStatusBarStyle == .lightContent)
        controller.viewWillDisappear(false)
        #expect(controller.preferredStatusBarStyle == .default)
    }

    @Test("窗口主题：挂进窗口即生效，切换主题跟着变，跟随系统时清除覆盖")
    func styleViewAppliesToItsWindow() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = WindowInterfaceStyle.StyleView()
        view.style = .dark
        #expect(window.overrideUserInterfaceStyle == .unspecified)
        window.addSubview(view)
        #expect(window.overrideUserInterfaceStyle == .dark)
        view.style = .light
        #expect(window.overrideUserInterfaceStyle == .light)
        view.style = .unspecified
        #expect(window.overrideUserInterfaceStyle == .unspecified)
    }
}
