#if DEBUG
import SwiftUI

enum G2PreviewMode: String {
    case shelf
    case shelfMiddle
    case shelfTail
    case picker
    case empty
    case importReview
    case importedShelf
    case twinNote
    case twinChoice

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
                } else if G2PreviewMode.current == .importReview {
                    ImportReviewPreviewHost()
                } else if G2PreviewMode.current == .twinNote || G2PreviewMode.current == .twinChoice {
                    NormalTwinPreviewHost()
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

private struct ImportReviewPreviewHost: View {
    @Environment(RollLibrary.self) private var library
    @State private var context: ImportSheetContext?
    @State private var didFinish = false

    var body: some View {
        Group {
            if didFinish {
                ShelfView()
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard context == nil, let draft = library.pendingImportDraft else { return }
            context = ImportSheetContext(draft: draft, picks: nil)
        }
        .onChange(of: context?.id) { _, id in
            if id == nil { didFinish = true }
        }
        .sheet(item: $context) { context in
            ImportRollSheet(context: context)
                .environment(library)
        }
    }
}

private struct NormalTwinPreviewHost: View {
    @Environment(NormalPhotoLibrary.self) private var library

    var body: some View {
        Group {
            if let record = library.photos.first {
                TwinNoteView(photoID: record.id)
            } else {
                ProgressView()
            }
        }
    }
}

enum G2PreviewFixture {
    static func seed(
        rollStore: RollStore,
        photoStore: PhotoStore,
        importEngine: ImportEngine?,
        for mode: G2PreviewMode
    ) {
        if mode == .twinNote || mode == .twinChoice {
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("normal-captures", isDirectory: true)
            try? FileManager.default.removeItem(at: directory)
            if let store = try? PhotoStore(directory: directory) {
                for index in 0..<(mode == .twinChoice ? 1 : 2) {
                    _ = try? store.savePhoto(
                        data: try! SyntheticCapture.makeHEIF(index: 70 + index),
                        orientation: 1,
                        width: 480,
                        height: 640,
                        filmSimID: "nuanyang400",
                        liveVideoData: nil,
                        location: nil,
                        takenAt: .now,
                        halfframeGroupID: "twin-preview"
                    )
                }
            }
            return
        }
        if mode == .importReview, let importEngine {
            _ = try? stagedDraft(engine: importEngine, name: "Imported roll", stockID: "kodak-portra-400", photoStart: 40)
            return
        }
        if mode == .importedShelf, let importEngine {
            let ids = ["kodak-portra-400", "fuji-c200", "fuji-quicksnap-400", "fuji-velvia-50"]
            for (index, id) in ids.enumerated() {
                guard let spec = RealFilmCatalog.all.first(where: { $0.id == id }),
                      var draft = try? stagedDraft(
                        engine: importEngine, name: spec.stock.displayName,
                        stockID: id, photoStart: 50 + index * 4
                      ) else { continue }
                var metadata = draft.metadata
                metadata.camera = index.isMultiple(of: 2) ? "Nikon FM2" : "Leica M4"
                metadata.lens = "50mm f/1.4"
                metadata.shootStartedAt = Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(index * 1000))
                metadata.shootEndedAt = Date(timeIntervalSince1970: 1_700_100_000 + TimeInterval(index * 1000))
                metadata.shootLocation = "乌鲁木齐"
                metadata.devMachine = "Frontier SP3000"
                metadata.devLab = "IFC Test Lab"
                metadata.labCompletedAt = Date(timeIntervalSince1970: 1_700_200_000 + TimeInterval(index * 1000))
                metadata.notes = "真实胶卷归档验收"
                draft.metadata = metadata
                if let updated = try? importEngine.update(draft, name: draft.name, format: nil, metadata: metadata),
                   let rollID = try? importEngine.createRoll(from: updated, rollStore: rollStore, photoStore: photoStore) {
                    _ = rollID
                    importEngine.deleteDraft(updated)
                }
            }
            return
        }

        let stocks: ArraySlice<FilmStock>
        switch mode {
        case .shelf:
            stocks = FilmStock.allStocks.prefix(6)
        case .shelfMiddle:
            stocks = FilmStock.allStocks.dropFirst(6).prefix(6)
        case .shelfTail:
            stocks = FilmStock.allStocks.dropFirst(12)
        case .picker, .empty, .importReview, .importedShelf, .twinNote, .twinChoice:
            return
        }
        try? RollLibrarySeed.seedDevelopedShelf(
            rollStore: rollStore, photoStore: photoStore,
            stocks: stocks, longNameFirst: mode == .shelf
        )
    }

    private static func stagedDraft(
        engine: ImportEngine,
        name: String,
        stockID: String,
        photoStart: Int
    ) throws -> ImportDraft {
        var draft = try engine.beginDraft(name: name, format: .full, identifiers: [nil, nil, nil])
        for slot in 0..<3 {
            draft = try engine.stage(draft, slot: slot, data: SyntheticCapture.makeHEIF(index: photoStart + slot))
        }
        var metadata = ImportArchiveMetadata(stockID: stockID)
        metadata.meteringISO = metadata.stock?.stock.iso
        return try engine.update(draft, name: name, format: nil, metadata: metadata)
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
        case .picker, .empty, .importReview, .importedShelf, .twinNote, .twinChoice:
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
