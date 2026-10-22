#if DEBUG
import SwiftUI

enum G2PreviewMode: String {
    case shelf
    case shelfMiddle
    case shelfTail
    case picker
    case empty

    static var current: G2PreviewMode? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-G2Preview"), arguments.indices.contains(index + 1) else {
            return nil
        }
        return G2PreviewMode(rawValue: arguments[index + 1])
    }
}

struct G2PreviewRoot: View {
    @State private var router = AppRouter()

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            Group {
                if G2PreviewMode.current == .picker {
                    FilmPickerView()
                } else {
                    ShelfView()
                }
            }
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
        .environment(router)
    }
}

enum G2PreviewFixture {
    /// 胶卷架预览种子：写入真实持久层（RollLibrary），视图接真后夹具同步迁移。
    static func seed(rollStore: RollStore, photoStore: PhotoStore, for mode: G2PreviewMode) {
        let stocks: ArraySlice<FilmStock>
        switch mode {
        case .shelf:
            stocks = FilmStock.allStocks.prefix(6)
        case .shelfMiddle:
            stocks = FilmStock.allStocks.dropFirst(6).prefix(6)
        case .shelfTail:
            stocks = FilmStock.allStocks.dropFirst(12)
        case .picker, .empty:
            return
        }
        try? RollLibrarySeed.seedDevelopedShelf(
            rollStore: rollStore, photoStore: photoStore,
            stocks: stocks, longNameFirst: mode == .shelf
        )
    }

    @MainActor
    static func makeStore(for mode: G2PreviewMode) -> MockRollStore {
        let store = MockRollStore(autoCompleteDevelop: false)
        let stocks: ArraySlice<FilmStock>
        switch mode {
        case .shelf:
            stocks = FilmStock.allStocks.prefix(6)
        case .shelfMiddle:
            stocks = FilmStock.allStocks.dropFirst(6).prefix(6)
        case .shelfTail:
            stocks = FilmStock.allStocks.dropFirst(12)
        case .picker, .empty:
            return store
        }

        for (index, stock) in stocks.enumerated() {
            let roll = store.loadFilm(stock, format: .full, capacity: index.isMultiple(of: 2) ? 36 : 12)
            if mode == .shelf, index == 0 {
                roll.name = "黄昏旅行与人像纪实的超长长长卷名"
            }
            _ = store.tapShutter(on: roll, freeAdvance: true)
            store.develop(roll)
            store.completeDeveloping(roll)
        }
        return store
    }
}
#endif
