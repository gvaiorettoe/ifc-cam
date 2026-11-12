//
//  GalleryView.swift
//  IFC Cam
//
//  相册（§3.4）：四分类分页——照片 / 旅行 / 图库 / 地图。
//  照片：普通模式原图与胶片参数的非破坏性实时渲染。
//  旅行：手动创建占位（智能建议待专项）。图库：自建相簿占位。
//  地图：MapKit 足迹钉，普通照片与已冲扫胶片卷（决策 #22/#30）。
//  拍摄中的卷内容在所有入口不可见（决策 #30）——照片页只列普通模式照片。
//

import MapKit
import SwiftUI

private struct GalleryCellFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct GalleryView: View {
    private enum Category: String, CaseIterable, Identifiable {
        case photos, trips, albums, map
        var id: String { rawValue }
    }

    @Environment(MockRollStore.self) private var store
    @Environment(NormalPhotoLibrary.self) private var normalPhotos
    @Environment(TripCenter.self) private var tripCenter
    @Environment(AppSettings.self) private var settings
    @State private var category: Category = .photos
    @State private var showTripCreate = false
    /// 多选模式（对齐 Web 相册选择栏 / 苹果原生相册）：长按或右上「选择」进入。
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []
    /// 长按触发后的短暂窗口内吞掉 Button 的抬手点按（Web 的 suppressClickUntil 同款）。
    @State private var suppressTapUntil = Date.distantPast
    @State private var showDeleteConfirm = false
    @State private var showRecentlyDeleted = false
    @State private var shareURLs: [URL]?
    @State private var sharePreparing = false
    @State private var actionError: String?
    /// 普通态点按打开的详情页（选择态点按只切换勾选，不导航）。
    @State private var openedPhotoID: String?
    @State private var cellFrames: [String: CGRect] = [:]
    @State private var dragSession: GalleryDragSelection?
    /// 网格长按计时：按压 0.45s 后触发多选（手写计时，见 cellPressGesture）。
    @State private var longPressTask: Task<Void, Never>?
    /// 本次按压是否已由长按触发多选（抬手时据此吞掉点按，无论按住多久）。
    @State private var longPressFired = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("home.album", selection: $category) {
                Text("gallery.photos").tag(Category.photos)
                Text("gallery.trips").tag(Category.trips)
                Text("gallery.albums").tag(Category.albums)
                Text("gallery.map").tag(Category.map)
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .background(Color(.systemBackground))
        .navigationTitle("home.album")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if category == .photos {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("gallery.recentlyDeleted", systemImage: "trash") {
                            showRecentlyDeleted = true
                        }
                        .accessibilityIdentifier("gallery.recentlyDeletedOpen")
                    } label: {
                        // 玻璃圆本身就是圆形底，图标不再带圈（见 TopBarButtons.swift）
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("gallery.recentlyDeleted")
                    .accessibilityIdentifier("gallery.recentlyDeletedMenu")
                }
                // Web 相册页右上角「选择」；仅照片页且有内容时出现。
                // 文字键保留系统胶囊，并与「⋯」圆隔开，不并成一条
                if !normalPhotos.photos.isEmpty {
                    TopBarCircleSpacer()
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(selecting ? "common.cancel" : "gallery.select") {
                            if selecting {
                                selectedIDs = []
                                selecting = false
                            } else {
                                selecting = true
                            }
                        }
                        .accessibilityIdentifier("gallery.select")
                    }
                }
            }
        }
        .onChange(of: category) { _, _ in exitSelection() }
        .onChange(of: normalPhotos.photos.map(\.id)) { _, ids in
            // 删除/新增后修剪选中集，避免悬空选中
            selectedIDs = selectedIDs.intersection(Set(ids))
        }
        .sheet(isPresented: $showTripCreate) {
            TripCreateSheet()
                .environment(tripCenter)
        }
        .sheet(isPresented: $showRecentlyDeleted) {
            RecentlyDeletedPhotosView()
                .environment(normalPhotos)
        }
        .sheet(isPresented: Binding(
            get: { shareURLs != nil },
            set: { if !$0 { shareURLs = nil } }
        )) {
            ActivityShareSheet(items: shareURLs ?? [])
        }
        .confirmationDialog("camera.filterChangeFailed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        ), titleVisibility: .visible) {
            Button("common.done") { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }

    private func exitSelection() {
        selecting = false
        selectedIDs = []
        dragSession = nil
        longPressTask?.cancel()
        longPressTask = nil
    }

    @ViewBuilder
    private var content: some View {
        switch category {
        case .photos:
            photosGrid
        case .trips:
            tripsPage
        case .albums:
            albumsPage
        case .map:
            mapPage
        }
    }

    // MARK: - 照片

    @ViewBuilder
    private var photosGrid: some View {
        if normalPhotos.photos.isEmpty {
            ContentUnavailableView {
                Label("gallery.noPhotos", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("gallery.noPhotosHint")
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 2)], spacing: 2) {
                    ForEach(normalPhotos.photos, id: \.id) { photo in
                        photoCell(photo)
                    }
                }
                .padding(2)
                .coordinateSpace(name: "galleryGrid")
                .onPreferenceChange(GalleryCellFrameKey.self) { cellFrames = $0 }
                .highPriorityGesture(selectionDrag, including: selecting ? .all : .none)
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { selectionBar }
            }
            .navigationDestination(item: $openedPhotoID) { id in
                NormalPhotoDetailView(photoID: id)
            }
        }
    }

    /// 网格单元：普通态点按进详情、长按进多选（苹果原生相册交互）；
    /// 选择态点按切换勾选。收藏角标对齐 Web（右下 ♥）。
    private func photoCell(_ photo: PhotoRecord) -> some View {
        Button {
            if Date() < suppressTapUntil { return }
            if selecting {
                toggleSelected(photo.id)
            } else {
                openedPhotoID = photo.id
            }
        } label: {
            NormalPhotoImage(record: photo, maxPixelSize: 360, contentMode: .fit)
                .aspectRatio(1, contentMode: .fit)
                .background(.black)
                .overlay(alignment: .bottomLeading) {
                    if let simID = photo.filmSimID,
                       let stock = FilmStock.allStocks.first(where: { $0.id == simID }) {
                        Text(stock.displayName)
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                            .padding(4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: selectedIDs.contains(photo.id)
                              ? "checkmark.circle.fill" : "circle")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.title3)
                            .shadow(radius: 1)
                            .padding(5)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if photo.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                            .padding(4)
                    }
                }
        }
        .buttonStyle(.plain)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: GalleryCellFrameKey.self,
                                       value: [photo.id: proxy.frame(in: .named("galleryGrid"))])
            }
        }
        // 手势树在长按切入选择态时保持稳定，才能同一次按压继续拖动。
        .simultaneousGesture(cellPressGesture(for: photo), including: .all)
        .accessibilityIdentifier("gallery.photoCell")
    }

    /// 长按 0.45s 进入多选。不用 onLongPressGesture：实测 Button + ScrollView 组合下
    /// 长按手势被吞（长按不触发、松手才补点按误开详情），改用 zero-distance 拖拽
    /// 手势在按下瞬间手动计时，拖动超过 12pt 或抬手即取消（滚动/点按不受影响）。
    private func cellPressGesture(for photo: PhotoRecord) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("galleryGrid"))
            .onChanged { value in
                if selecting {
                    if dragSession == nil {
                        dragSession = GalleryDragSelection(
                            startID: photo.id,
                            orderedIDs: normalPhotos.photos.map(\.id),
                            selectedIDs: selectedIDs)
                    }
                    updateDragSelection(at: value.location)
                    return
                }
                if longPressTask == nil {
                    longPressFired = false
                    let id = photo.id
                    longPressTask = Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            guard !selecting else { return }
                            IFCHaptics.selection(enabled: settings.haptics)
                            selecting = true
                            dragSession = GalleryDragSelection(
                                startID: id,
                                orderedIDs: normalPhotos.photos.map(\.id),
                                selectedIDs: selectedIDs)
                            selectedIDs.insert(id)
                            longPressFired = true
                        }
                    }
                }
                if abs(value.translation.width) > 12 || abs(value.translation.height) > 12 {
                    longPressTask?.cancel()
                    longPressTask = nil
                }
            }
            .onEnded { _ in
                longPressTask?.cancel()
                longPressTask = nil
                // 长按已触发多选：抬手点按一律吞掉（无论按住多久），防止误开详情或反选
                if longPressFired {
                    suppressTapUntil = Date().addingTimeInterval(0.3)
                    longPressFired = false
                }
                dragSession = nil
            }
    }

    /// 选择态从按下格到当前格形成连续范围；回拖时恢复手势前的选择。
    private var selectionDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("galleryGrid"))
            .onChanged { value in
                guard selecting else { return }
                if dragSession == nil {
                    guard let start = photoID(at: value.startLocation) else { return }
                    dragSession = GalleryDragSelection(
                        startID: start,
                        orderedIDs: normalPhotos.photos.map(\.id),
                        selectedIDs: selectedIDs)
                }
                updateDragSelection(at: value.location)
            }
            .onEnded { _ in
                dragSession = nil
                suppressTapUntil = Date().addingTimeInterval(0.3)
            }
    }

    private func updateDragSelection(at point: CGPoint) {
        guard let id = photoID(at: point),
              let selection = dragSession?.selection(through: id) else { return }
        selectedIDs = selection
    }

    private func photoID(at point: CGPoint) -> String? {
        cellFrames.first { $0.value.contains(point) }?.key
    }

    /// 多选底部操作栏（对齐 Web 相册选择栏；相簿为 Mock，「移动相簿」暂缓）。
    private var selectionBar: some View {
        HStack(spacing: 26) {
            Text("gallery.selectedCount \(selectedIDs.count)")
                .accessibilityIdentifier("gallery.selectedCount")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .leading)
            Spacer()
            Button { shareSelected() } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .disabled(selectedIDs.isEmpty || sharePreparing)
            .accessibilityIdentifier("gallery.share")
            Button { favoriteSelected() } label: {
                Image(systemName: allSelectedFavorited ? "heart.slash" : "heart")
            }
            .disabled(selectedIDs.isEmpty)
            .accessibilityIdentifier("gallery.favorite")
            Button { pairSelected() } label: {
                Image(systemName: "rectangle.split.2x1")
            }
            .disabled(!canPair)
            .accessibilityIdentifier("gallery.pair")
            Button { showDeleteConfirm = true } label: {
                Image(systemName: "trash")
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .disabled(selectedIDs.isEmpty)
            .accessibilityIdentifier("gallery.delete")
            .confirmationDialog("gallery.deleteTitle \(selectedIDs.count)",
                                isPresented: $showDeleteConfirm,
                                titleVisibility: .hidden) {
                if selectedIDs.count == 1 {
                    Button("gallery.deletePhoto", role: .destructive, action: deleteSelected)
                        .accessibilityIdentifier("gallery.deleteConfirm")
                } else {
                    Button("gallery.deletePhotos \(selectedIDs.count)", role: .destructive, action: deleteSelected)
                        .accessibilityIdentifier("gallery.deleteConfirm")
                }
            } message: {
                Text(selectedIDs.count == 1 ? "gallery.deleteSingleHint" : "gallery.deleteHint")
            }
        }
        .font(.title3)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var allSelectedFavorited: Bool {
        let selected = normalPhotos.photos.filter { selectedIDs.contains($0.id) }
        return !selected.isEmpty && selected.allSatisfy(\.isFavorite)
    }

    /// 恰好 2 张且均未配对时可用（半格同格组，§3.1）。
    private var canPair: Bool {
        guard selectedIDs.count == 2 else { return false }
        return normalPhotos.photos
            .filter { selectedIDs.contains($0.id) }
            .allSatisfy { $0.halfframeGroupID == nil }
    }

    private func toggleSelected(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func shareSelected() {
        let records = normalPhotos.photos.filter { selectedIDs.contains($0.id) }
        guard !records.isEmpty, !sharePreparing else { return }
        sharePreparing = true
        Task {
            defer { sharePreparing = false }
            do {
                shareURLs = try await PhotoSharePreparation.prepareFiles(
                    for: records, library: normalPhotos)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    /// Web 语义：全部已收藏则取消收藏，否则全部收藏。
    private func favoriteSelected() {
        let records = normalPhotos.photos.filter { selectedIDs.contains($0.id) }
        guard !records.isEmpty else { return }
        let target = !records.allSatisfy(\.isFavorite)
        Task {
            do {
                for record in records {
                    try await normalPhotos.setFavorite(photoID: record.id, target)
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func pairSelected() {
        let records = normalPhotos.photos.filter { selectedIDs.contains($0.id) }
        guard records.count == 2, records.allSatisfy({ $0.halfframeGroupID == nil }) else { return }
        let groupID = UUID().uuidString
        Task {
            do {
                for record in records {
                    try await normalPhotos.assignHalfframeGroup(photoID: record.id, groupID: groupID)
                }
                exitSelection()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func deleteSelected() {
        let ids = selectedIDs
        Task {
            do {
                for id in ids {
                    try await normalPhotos.delete(photoID: id)
                }
                exitSelection()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    // MARK: - 旅行（真实 TripStore；手动创建为主，决策 #6；智能建议 UI 待专项）

    @ViewBuilder
    private var tripsPage: some View {
        if tripCenter.trips.isEmpty {
            ContentUnavailableView {
                Label("gallery.noTrips", systemImage: "suitcase")
            } description: {
                Text("gallery.noTripsHint")
            } actions: {
                Button { showTripCreate = true } label: {
                    Label("gallery.newTrip", systemImage: "plus")
                }
                .accessibilityIdentifier("gallery.newTrip")
            }
        } else {
            List {
                ForEach(tripCenter.trips) { trip in
                    NavigationLink(value: AppRoute.tripDetail(trip.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(trip.name)
                                .font(.subheadline.weight(.medium))
                            Text("\(trip.startDate.formatted(date: .abbreviated, time: .omitted)) – \(trip.endDate.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("trip.photoCount \(tripCenter.photoCount(in: trip))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("gallery.tripLink")
                }
                Button { showTripCreate = true } label: {
                    Label("gallery.newTrip", systemImage: "plus")
                }
                .accessibilityIdentifier("gallery.newTrip")
            }
            .listStyle(.plain)
        }
    }

    // MARK: - 图库（自建相簿占位）

    @ViewBuilder
    private var albumsPage: some View {
        if store.albums.isEmpty {
            ContentUnavailableView {
                Label("gallery.noAlbums", systemImage: "rectangle.stack")
            } description: {
                Text("gallery.noAlbumsHint")
            } actions: {
                Button(action: addSampleAlbum) {
                    Label("gallery.newAlbum", systemImage: "plus")
                }
            }
        } else {
            List {
                ForEach(store.albums) { album in
                    Label(album.name, systemImage: "rectangle.stack")
                }
                Button(action: addSampleAlbum) {
                    Label("gallery.newAlbum", systemImage: "plus")
                }
            }
            .listStyle(.plain)
        }
    }

    private func addSampleAlbum() {
        store.albums.append(MockAlbum(name: String(localized: "gallery.sampleAlbum")))
    }

    // MARK: - 地图（决策 #22：足迹钉 + 地点反解析缓存；按旅行过滤待旅行专项）

    private var mapPage: some View {
        FootprintMapPage(photoStore: normalPhotos.store)
    }
}

/// 新建旅行（最小常规表单：名称 + 起止日期；决策 #6 手动创建为主）。
private struct TripCreateSheet: View {
    @Environment(TripCenter.self) private var tripCenter
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var startDate = Date.now
    @State private var endDate = Date.now

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("trip.nameLabel", text: $name)
                }
                Section {
                    DatePicker("trip.startDate", selection: $startDate, displayedComponents: .date)
                    DatePicker("trip.endDate", selection: $endDate, displayedComponents: .date)
                }
            }
            .navigationTitle("gallery.newTrip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        _ = try? tripCenter.createTrip(
                            name: clean, startDate: startDate, endDate: max(endDate, startDate))
                        dismiss()
                    } label: {
                        ConfirmToolbarLabel()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("trip.create.confirm")
                }
            }
        }
    }
}

/// 足迹地图页：MapKit 钉出所有带位置的照片（决策 #22）。
/// 地点名反解析结果缓存在照片记录（FootprintLibrary.reload 写回），不频繁反解析。
private struct FootprintMapPage: View {
    let photoStore: PhotoStore?
    @Environment(RollLibrary.self) private var rollLibrary

    @State private var footprints: FootprintLibrary?
    @State private var cameraPosition: MapCameraPosition = .automatic

    var body: some View {
        Group {
            if let footprints {
                Map(position: $cameraPosition) {
                    ForEach(footprints.points) { point in
                        Marker(point.placeName ?? "",
                               monogram: Text("\(footprints.points.firstIndex(of: point).map { $0 + 1 } ?? 0)"),
                               coordinate: point.coordinate)
                            .tint(.orange)
                    }
                }
                .mapStyle(.standard(elevation: .flat))
                .overlay(alignment: .bottom) {
                    if footprints.points.isEmpty {
                        Text("gallery.mapPlaceholder")
                            .font(.subheadline)
                            .padding(12)
                            .background(.regularMaterial, in: .rect(cornerRadius: 12))
                            .padding()
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("gallery.map", systemImage: "map")
                } description: {
                    Text("gallery.mapPlaceholder")
                }
            }
        }
        .task {
            if footprints == nil {
                footprints = FootprintLibrary(
                    photoStore: photoStore,
                    rollStore: rollLibrary.rollStore,
                    filmPhotoStore: rollLibrary.photoStore,
                    geocoder: CLGeocoderReverse()
                )
            }
            await footprints?.reload()
        }
    }
}

#Preview {
    NavigationStack {
        GalleryView()
    }
    .environment(MockRollStore.preview)
    .environment(RollLibrary.fallback())
    .environment(NormalPhotoLibrary())
    .environment(TripCenter(library: NormalPhotoLibrary()))
    .environment(AppSettings())
}
