//
//  ContentView.swift
//  IFC Cam
//
//  根视图：单 NavigationStack + 类型化路由（swiftui-patterns：MV、NavigationStack）。
//  页面间跳转经 AppRouter（环境注入）；胶卷相关页面读 RollLibrary（真实持久层），
//  普通模式/设置读 NormalPhotoLibrary/AppSettings。
//

import SwiftUI

/// 类型化导航路由。
enum AppRoute: Hashable {
    case normalCamera
    case filmPicker
    case filmCamera(Int64)
    case shelf
    case gallery
    case settings
    case rollDetail(Int64)
    /// 半格同格选择页（§3.1：半格拍完第一张进入；参数为第一张的照片 ID）。
    case normalTwin(photoID: String)
    /// 回忆列表（按日分组）。
    case memories
    /// 某段回忆的照片详情（参数为 MemoryGroup.id）。
    case memoryDetail(String)
    /// 旅行详情（参数为 Trip.id）。
    case tripDetail(String)
    /// 技术验证页（调试）：真机相机采集 + PhotoStore 可靠保存验证。
    case lab
    /// 账号与同步（计划 E 客户端）。
    case accountSync
}

@MainActor
@Observable
final class AppRouter {
    var path = NavigationPath()
    /// 半格第一张待配对：从同格页返回普通取景器时保留。
    var pendingTwinPhotoID: String?

    /// 封卷等需要重置导航的场景：回首页后只保留目标页。
    func reset(to route: AppRoute? = nil) {
        path.removeLast(path.count)
        if let route { path.append(route) }
    }
}

struct ContentView: View {
    @State private var router = AppRouter()
    @Environment(RollLibrary.self) private var library

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            HomeView()
                .navigationDestination(for: AppRoute.self) { route in
                    switch route {
                    case .normalCamera:
                        NormalCameraView()
                    case .filmPicker:
                        FilmPickerView()
                    case .filmCamera(let rollID):
                        FilmCameraView(rollID: rollID)
                    case .shelf:
                        ShelfView()
                    case .gallery:
                        GalleryView()
                    case .normalTwin(let photoID):
                        TwinNoteView(photoID: photoID)
                    case .settings:
                        SettingsView()
                    case .rollDetail(let rollID):
                        RollDetailView(rollID: rollID)
                    case .memories:
                        MemoriesView()
                    case .memoryDetail(let groupID):
                        MemoryDetailView(groupID: groupID)
                    case .tripDetail(let tripID):
                        TripDetailView(tripID: tripID)
                    case .lab:
                        LabView()
                    case .accountSync:
                        AccountSyncView()
                    }
                }
        }
        .disabled(library.developCenter?.isPumping == true)
        .overlay {
            if let center = library.developCenter, center.isPumping {
                BlockingDevelopProgress(progress: center.progress)
            }
        }
        .environment(router)
    }
}

/// Keeps the saved task's real progress visible while full-resolution developing
/// occupies the device. The underlying navigation and controls are disabled.
private struct BlockingDevelopProgress: View {
    let progress: (done: Int, total: Int, rollName: String)?

    var body: some View {
        ZStack {
            Color.black.opacity(0.30).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "film.stack")
                    .font(.system(size: 30, weight: .light))
                Text("develop.bg.title")
                    .font(.headline)
                if let progress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                        .tint(.white)
                    Text("\(progress.done) / \(progress.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(width: 228)
            .padding(28)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.24), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.26), radius: 28, y: 12)
        }
        .accessibilityIdentifier("develop.blocking")
        .transition(.opacity)
    }
}

#Preview {
    ContentView()
        .environment(RollLibrary.preview)
        .environment(MockRollStore.preview)
        .environment(NormalPhotoLibrary())
        .environment(TripCenter(library: NormalPhotoLibrary()))
        .environment(MemoryCenter(library: NormalPhotoLibrary()))
        .environment(AppSettings())
}
