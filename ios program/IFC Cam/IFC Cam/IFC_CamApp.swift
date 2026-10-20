//
//  IFC_CamApp.swift
//  IFC Cam
//
//  App 入口：注入内存 mock 数据层与设置；语言经 `.environment(\.locale, …)`
//  全局生效（跟随系统/手动切换，重启后保留）；主题映射明暗外观；强调色经 tint。
//

import SwiftUI

@main
struct IFC_CamApp: App {
    @State private var store = MockRollStore()
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(settings)
                .environment(\.locale, settings.resolvedLocale)
                .preferredColorScheme(settings.theme.colorScheme)
                .tint(settings.accent.color)
        }
    }
}
