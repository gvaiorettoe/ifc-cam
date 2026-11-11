//
//  WindowAppearance.swift
//  IFC Cam
//
//  App 主题与状态栏文字颜色（2026-11-11）。
//
//  背景：浅色主题下，黑底照片详情页的状态栏（时间、电量）是黑字，压在黑底上看不见。
//  SwiftUI 没有单页设置状态栏样式的接口；toolbarColorScheme 只改导航栏，不改状态栏。
//  根 hosting controller 会把 childForStatusBarStyle 交给页面里最新的
//  UIViewControllerRepresentable，但前提是 App 里没有任何地方设 preferredColorScheme
//  （实测同此；出处 https://github.com/avibe-bot/avibe/pull/3404 的 ios/README.md）。
//  因此主题改为直接设置所在窗口的 overrideUserInterfaceStyle（UIKit 的标准做法，
//  弹出的面板、提醒随窗口一起换色），黑底页面再用 LightStatusBar 单独要浅色状态栏。
//

import SwiftUI
import UIKit

extension View {
    /// 把 App 主题套到所在窗口：浅色 / 深色 / nil = 跟随系统。只在根视图用一次，
    /// 代替 preferredColorScheme（见文件头说明）。
    func windowInterfaceStyle(_ scheme: ColorScheme?) -> some View {
        background {
            WindowInterfaceStyle(scheme: scheme)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// 黑底全屏页面：页面显示期间状态栏用浅色文字，离开后交还主题默认。
    func lightStatusBar() -> some View {
        background {
            LightStatusBar()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct WindowInterfaceStyle: UIViewRepresentable {
    let scheme: ColorScheme?

    static func style(for scheme: ColorScheme?) -> UIUserInterfaceStyle {
        if scheme == .light { return .light }
        if scheme == .dark { return .dark }
        return .unspecified
    }

    func makeUIView(context: Context) -> StyleView { StyleView() }

    func updateUIView(_ view: StyleView, context: Context) {
        view.style = Self.style(for: scheme)
    }

    final class StyleView: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}

struct LightStatusBar: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        /// 只在页面真正显示时要浅色字；返回手势一开始就交还，避免浅色页面配白字。
        private var isOnScreen = false {
            didSet {
                guard isOnScreen != oldValue else { return }
                setNeedsStatusBarAppearanceUpdate()
                view.window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
            }
        }

        override var preferredStatusBarStyle: UIStatusBarStyle {
            isOnScreen ? .lightContent : .default
        }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            isOnScreen = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            isOnScreen = false
        }
    }
}
