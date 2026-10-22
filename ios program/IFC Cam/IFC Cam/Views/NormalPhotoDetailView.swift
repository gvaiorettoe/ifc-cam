import SwiftUI

/// 普通模式照片详情：左右翻照片，当前照片从原图和配方重建显示。
/// photoIDs 可限定翻页范围（如某段回忆的照片组）；nil 表示全库。
///
/// 交互对齐苹果原生相册 / Web 查看器（2026-10-22 补齐）：
/// - 1× 横向滑动翻页（TabView 独占，子视图不再吞手势）；
/// - 竖向下滑跟手退出：照片缩小 + 黑底渐隐，松手过阈退出、未过阈回弹；
/// - 底部工具栏：分享 / 收藏 / 信息 / 删除（Web 查看器同一套，换滤镜与记录留在右上）；
/// - 顶部中央：地点 + 拍摄时间（Web 查看器 meta）。
struct NormalPhotoDetailView: View {
    let photoID: String
    /// 限定翻页范围的照片 ID 子集（顺序即翻页顺序）；nil 表示全库。
    let photoIDs: [String]?

    @Environment(\.dismiss) private var dismiss
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var selectedPhotoID: String
    @State private var pagingLocked = false
    @State private var changeError: String?
    @State private var showNoteEditor = false
    @State private var showInfo = false
    @State private var showDeleteConfirm = false
    @State private var shareURLs: [URL]?
    @State private var sharePreparing = false
    /// 下滑退出：当前竖向跟手位移；0 = 未拖动。
    @State private var dismissOffset: CGFloat = 0
    /// 本次拖动是否已判定为「下滑退出」（起点竖向主导才接管，避免与横滑翻页打架）。
    @State private var dismissDragging = false

    init(photoID: String, photoIDs: [String]? = nil) {
        self.photoID = photoID
        self.photoIDs = photoIDs
        _selectedPhotoID = State(initialValue: photoID)
    }

    /// 当前可翻页的照片；子集模式下按给定 ID 顺序过滤全库。
    private var visiblePhotos: [PhotoRecord] {
        guard let photoIDs else { return library.photos }
        let byID = Dictionary(library.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return photoIDs.compactMap { byID[$0] }
    }

    private var selectedRecord: PhotoRecord? {
        visiblePhotos.first { $0.id == selectedPhotoID }
    }

    /// 下滑进度 0…1（400pt 拉满），驱动背景渐隐与照片缩小。
    private var dismissProgress: Double {
        min(1, Double(dismissOffset) / 400)
    }

    var body: some View {
        Group {
            if let record = selectedRecord {
                ZStack {
                    // 查看器底色：跟手渐隐，露出底下的图库网格（苹果式）
                    Color.black.opacity(1 - dismissProgress).ignoresSafeArea()
                    GeometryReader { geometry in
                        TabView(selection: $selectedPhotoID) {
                            ForEach(visiblePhotos, id: \.id) { record in
                                NormalPhotoZoomView(record: record,
                                                    isCurrent: record.id == selectedPhotoID,
                                                    pagingLocked: $pagingLocked)
                                    .frame(width: geometry.size.width, height: geometry.size.height)
                                    .tag(record.id)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .scrollDisabled(pagingLocked)
                    }
                    .offset(y: dismissOffset)
                    .scaleEffect(max(0.85, 1 - dismissOffset / 1500))
                    .simultaneousGesture(dismissGesture)
                }
                // 半格「记录一下」旁注展示（§3.1）：有文字的片在底部工具栏上方贴一条，点按可编辑
                .overlay(alignment: .bottom) {
                    if let note = record.note, !note.isEmpty {
                        Button { showNoteEditor = true } label: {
                            Text(note)
                                .font(.callout)
                                .lineLimit(3)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 64)
                        .accessibilityIdentifier("detail.noteBanner")
                    }
                }
                .onChange(of: selectedPhotoID) { _, _ in pagingLocked = false }
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(record.locationName ?? String(localized: "gallery.photos"))
                                .font(.headline)
                                .lineLimit(1)
                            Text((record.takenAt ?? record.createdAt)
                                .formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showNoteEditor = true } label: {
                            Label("twin.recordNote", systemImage: "text.bubble")
                        }
                        .accessibilityIdentifier("detail.noteEdit")
                    }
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
                    ToolbarItem(placement: .bottomBar) {
                        HStack {
                            Button { shareCurrent(record) } label: {
                                if sharePreparing {
                                    ProgressView()
                                } else {
                                    Label("export.share", systemImage: "square.and.arrow.up")
                                }
                            }
                            .disabled(sharePreparing)
                            .accessibilityIdentifier("detail.share")
                            Spacer()
                            Button { toggleFavorite(record) } label: {
                                Label(record.isFavorite ? "gallery.unfavorite" : "gallery.favorite",
                                      systemImage: record.isFavorite ? "heart.fill" : "heart")
                                    .foregroundStyle(record.isFavorite ? .red : .primary)
                            }
                            .accessibilityIdentifier("detail.favorite")
                            Spacer()
                            Button { showInfo = true } label: {
                                Label("gallery.info", systemImage: "info.circle")
                            }
                            .accessibilityIdentifier("detail.info")
                            Spacer()
                            Button(role: .destructive) { showDeleteConfirm = true } label: {
                                Label("gallery.delete", systemImage: "trash")
                            }
                            .accessibilityIdentifier("detail.delete")
                        }
                    }
                }
                .sheet(isPresented: $showNoteEditor) {
                    NoteEditSheet(photoID: selectedPhotoID)
                }
                .sheet(isPresented: $showInfo) {
                    PhotoInfoSheet(record: record)
                }
                .sheet(isPresented: Binding(
                    get: { shareURLs != nil },
                    set: { if !$0 { shareURLs = nil } }
                )) {
                    ActivityShareSheet(items: shareURLs ?? [])
                }
                .confirmationDialog(
                    Text("gallery.deleteTitle 1"),
                    isPresented: $showDeleteConfirm,
                    titleVisibility: .visible
                ) {
                    Button("gallery.delete", role: .destructive) { deleteCurrent(record) }
                    Button("common.cancel", role: .cancel) {}
                } message: {
                    Text("gallery.deleteHint")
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

    /// 下滑退出手势：只在起点竖向主导时接管（横滑归 TabView 翻页；放大中归缩放平移）。
    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !pagingLocked else { return }
                let dy = value.translation.height
                let dx = value.translation.width
                if !dismissDragging {
                    guard dy > 8, dy > abs(dx) * 1.2 else { return }
                    dismissDragging = true
                }
                dismissOffset = max(0, dy)
            }
            .onEnded { value in
                guard !pagingLocked else { dismissDragging = false; dismissOffset = 0; return }
                defer { dismissDragging = false }
                let dy = value.translation.height
                let shouldDismiss = dismissDragging
                    && (dy > 120 || value.predictedEndTranslation.height > 250)
                if shouldDismiss {
                    dismiss()
                } else {
                    withAnimation(.spring(duration: 0.25)) {
                        dismissOffset = 0
                    }
                }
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

    private func shareCurrent(_ record: PhotoRecord) {
        sharePreparing = true
        Task {
            do {
                shareURLs = try await PhotoSharePreparation.prepareFiles(for: [record], library: library)
            } catch {
                changeError = String(localized: "camera.filterChangeFailed")
                print("[NormalPhotoDetailView] share prepare failed: \(error)")
            }
            sharePreparing = false
        }
    }

    private func toggleFavorite(_ record: PhotoRecord) {
        Task {
            do {
                try await library.setFavorite(photoID: record.id, !record.isFavorite)
            } catch {
                changeError = String(localized: "camera.filterChangeFailed")
                print("[NormalPhotoDetailView] favorite failed: \(error)")
            }
        }
    }

    private func deleteCurrent(_ record: PhotoRecord) {
        Task {
            do {
                try await library.delete(photoID: record.id)
                dismiss()
            } catch {
                changeError = String(localized: "camera.filterChangeFailed")
                print("[NormalPhotoDetailView] delete failed: \(error)")
            }
        }
    }
}

/// 照片信息面板（Web 查看器 info 抽屉的精简版）：时间/地点/胶卷/尺寸 + 备注编辑入口。
private struct PhotoInfoSheet: View {
    let record: PhotoRecord

    @Environment(\.dismiss) private var dismiss
    @State private var showNoteEditor = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("gallery.infoTime") {
                        Text((record.takenAt ?? record.createdAt)
                            .formatted(date: .complete, time: .shortened))
                    }
                    LabeledContent("gallery.infoLocation") {
                        Text(locationLabel)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("gallery.infoFilm") {
                        Text(filmLabel)
                    }
                    LabeledContent("gallery.infoSize") {
                        Text("\(record.width) × \(record.height) · \(sizeLabel)")
                    }
                }
                Section {
                    Button { showNoteEditor = true } label: {
                        LabeledContent("gallery.infoNote") {
                            Text(record.note?.isEmpty == false ? record.note! : String(localized: "frame.noteAction"))
                                .foregroundStyle(record.note?.isEmpty == false ? .primary : Color.accentColor)
                                .lineLimit(1)
                        }
                    }
                    .accessibilityIdentifier("detail.infoNote")
                }
            }
            .navigationTitle("gallery.info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }
                }
            }
            .sheet(isPresented: $showNoteEditor) {
                NoteEditSheet(photoID: record.id)
            }
        }
    }

    private var locationLabel: String {
        if let name = record.locationName, !name.isEmpty { return name }
        if let lat = record.latitude, let lng = record.longitude {
            return String(format: "%.4f, %.4f", lat, lng)
        }
        return String(localized: "gallery.noLocation")
    }

    private var filmLabel: String {
        guard let simID = record.filmSimID,
              let stock = FilmStock.allStocks.first(where: { $0.id == simID }) else {
            return String(localized: "camera.noFilter")
        }
        return stock.displayName
    }

    private var sizeLabel: String {
        let bytes = Double(record.byteSize)
        if bytes >= 1_048_576 {
            return String(format: "%.1f MB", bytes / 1_048_576)
        }
        return String(format: "%.0f KB", bytes / 1024)
    }
}
