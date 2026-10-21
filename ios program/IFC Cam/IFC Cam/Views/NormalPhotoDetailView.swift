import SwiftUI

/// 普通模式照片详情：左右翻照片，当前照片从原图和配方重建显示。
struct NormalPhotoDetailView: View {
    let photoID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var selectedPhotoID: String
    @State private var pagingLocked = false
    @State private var changeError: String?

    init(photoID: String) {
        self.photoID = photoID
        _selectedPhotoID = State(initialValue: photoID)
    }

    private var selectedRecord: PhotoRecord? {
        library.photos.first { $0.id == selectedPhotoID }
    }

    var body: some View {
        Group {
            if selectedRecord != nil {
                GeometryReader { geometry in
                    TabView(selection: $selectedPhotoID) {
                        ForEach(library.photos, id: \.id) { record in
                            NormalPhotoZoomView(record: record,
                                                isCurrent: record.id == selectedPhotoID,
                                                pagingLocked: $pagingLocked,
                                                dismiss: { dismiss() })
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .tag(record.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .scrollDisabled(pagingLocked)
                }
                .onChange(of: selectedPhotoID) { _, _ in pagingLocked = false }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("camera.noFilter") { selectFilm(nil) }
                            ForEach(FilmStock.allStocks) { stock in
                                Button(stock.displayName) { selectFilm(stock) }
                            }
                        } label: {
                            Label("camera.filmSim", systemImage: "camera.filters")
                        }
                    }
                }
            } else {
                ContentUnavailableView("gallery.noPhotos", systemImage: "photo")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .alert("camera.filterChangeFailed", isPresented: Binding(
            get: { changeError != nil },
            set: { if !$0 { changeError = nil } }
        )) {
            Button("common.done") { changeError = nil }
        } message: {
            Text(changeError ?? "")
        }
    }

    private func selectFilm(_ stock: FilmStock?) {
        let targetID = selectedPhotoID
        Task {
            do {
                try await library.changeFilm(photoID: targetID, filmSimID: stock?.id)
            } catch {
                changeError = String(localized: "camera.filterChangeFailed")
                print("[NormalPhotoDetailView] filter change failed: \(error)")
            }
        }
    }
}
