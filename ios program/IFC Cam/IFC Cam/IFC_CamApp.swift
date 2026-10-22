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
    @State private var normalPhotos = NormalPhotoLibrary()
    @State private var settings = AppSettings()
    /// 生产冲扫中枢：后台任务 + 完成通知 + 进度发布（装配失败时降级为 nil，不影响拍摄）。
    @State private var developCenter: DevelopCenter?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // BGTaskScheduler 注册必须在启动完成前（background-processing skill 硬性要求）。
        DevelopBackgroundController.bootstrap()
        #if DEBUG
        guard let mode = G2PreviewMode.current else { return }
        _store = State(initialValue: G2PreviewFixture.makeStore(for: mode))
        #endif
    }

    var body: some Scene {
        WindowGroup {
            rootContent
                .environment(store)
                .environment(normalPhotos)
                .environment(settings)
                .environment(developCenter)
                .environment(\.locale, settings.resolvedLocale)
                .preferredColorScheme(settings.theme.colorScheme)
                .tint(settings.accent.color)
                .task {
                    guard developCenter == nil, let center = DevelopCenter.production() else { return }
                    developCenter = center
                    DevelopBackgroundController.shared.onBackgroundWake = { sink in
                        await center.pumpFromBackground(progressSink: sink)
                    }
                    center.recoverAndPumpOnLaunch()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        developCenter?.appEnteredBackground()
                    }
                }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        #if DEBUG
        if G2PreviewMode.current == nil {
            ContentView()
        } else {
            G2PreviewRoot()
        }
        #else
        ContentView()
        #endif
    }
}
