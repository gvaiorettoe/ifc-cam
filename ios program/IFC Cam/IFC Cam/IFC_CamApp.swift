//
//  IFC_CamApp.swift
//  IFC Cam
//
//  App 入口：注入真实持久层（RollLibrary：RollStore + PhotoStore + DevelopCenter，
//  启动即建、一次持有）与设置；MockRollStore 保留给图库占位集合与 #Preview/单元测试。
//  语言经 `.environment(\.locale, …)` 全局生效（跟随系统/手动切换，重启后保留）；
//  主题映射明暗外观；强调色经 tint。
//  DEBUG 夹具：-UITestFixture（empty/seeded，先清库再种子）与 -G2Preview（格子柜种子）。
//

import SwiftUI

@main
struct IFC_CamApp: App {
    @State private var store = MockRollStore()
    @State private var normalPhotos: NormalPhotoLibrary
    @State private var settings = AppSettings()
    /// 真实卷库会话层：生产库 + 冲扫中枢（装配失败兜底临时库，界面可用但数据不跨启动）。
    @State private var library: RollLibrary
    /// 回忆会话层（持久化记录 + 状态位；挂在普通模式照片库上）。
    @State private var memories: MemoryCenter
    /// 旅行会话层（真实 TripStore；小册生成入口）。
    @State private var trips: TripCenter
    /// 账号与同步会话层（计划 E；游客默认，登录自愿增强）。
    @State private var account: AccountCenter
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // BGTaskScheduler 注册必须在启动完成前（background-processing skill 硬性要求）。
        DevelopBackgroundController.bootstrap()
        #if DEBUG
        UITestFixture.resetStoreDirectoriesIfRequested()
        #endif
        let library = RollLibrary.production() ?? RollLibrary.fallback()
        if let center = library.developCenter {
            DevelopBackgroundController.shared.onBackgroundWake = { sink in
                await center.pumpFromBackground(progressSink: sink)
            }
        }
        #if DEBUG
        UITestFixture.seedIfRequested(rollStore: library.rollStore, photoStore: library.photoStore)
        UITestFixture.seedNormalPhotosIfRequested()
        if let mode = G2PreviewMode.current {
            G2PreviewFixture.seed(
                rollStore: library.rollStore,
                photoStore: library.photoStore,
                importEngine: library.importEngine,
                for: mode
            )
            _store = State(initialValue: G2PreviewFixture.makeStore(for: mode))
        }
        #endif
        _library = State(initialValue: library)
        library.refresh()
        let normalPhotos = NormalPhotoLibrary()
        _normalPhotos = State(initialValue: normalPhotos)
        _memories = State(initialValue: MemoryCenter(library: normalPhotos))
        _trips = State(initialValue: TripCenter(library: normalPhotos))
        _account = State(initialValue: AccountCenter.production(
            library: library, normalPhotos: normalPhotos))
    }

    var body: some Scene {
        WindowGroup {
            rootContent
                .environment(store)
                .environment(library)
                .environment(normalPhotos)
                .environment(memories)
                .environment(trips)
                .environment(account)
                .environment(settings)
                .environment(library.developCenter)
                .environment(\.locale, settings.resolvedLocale)
                // 主题套在窗口上而非 preferredColorScheme：后者会让黑底页无法单独改状态栏颜色
                // （见 Views/WindowAppearance.swift）
                .windowInterfaceStyle(settings.theme.colorScheme)
                .tint(settings.accent.color)
                .task {
                    DevelopWorkloadPolicy.shared.setForeground(scenePhase == .active)
                    guard let center = library.developCenter else { return }
                    center.recoverAndPumpOnLaunch()
                }
                .onChange(of: scenePhase) { _, phase in
                    DevelopWorkloadPolicy.shared.setForeground(phase == .active)
                    if phase == .background {
                        library.developCenter?.appEnteredBackground()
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
