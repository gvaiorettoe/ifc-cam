//
//  RecentlyDeletedView.swift
//  IFC Cam
//
//  普通模式「最近删除」（2026-11-11 用户要求与 iPhone 相册的「最近删除」一致）：
//  - 方格网格：每格正方形裁切，底部叠「剩余 N 天」。原网格把填充图直接设 aspectRatio(.fill)，
//    图片撑出格子互相重叠，点按也会落到别的格上；
//  - 点按进入大图（可左右翻看），底栏「删除」「恢复」；恢复或删除后切到下一张，删光才回网格；
//  - 右上「选择」进入多选：选中后底栏为「删除」「恢复」，未选中时为「全部删除」「全部恢复」，
//    批量操作先确认。
//  正方形格的写法同 kandotrun/afterimage-app PR #5；选择、全部恢复/删除与剩余天数同
//  AtelierSuite/Albums PR #146：
//  https://github.com/kandotrun/afterimage-app/pull/5
//  https://github.com/AtelierSuite/Albums/pull/146
//

import SwiftUI

/// 30 天保留期的剩余天数（与 PhotoStore.purgeExpiredDeleted 同一口径）。
enum RecentlyDeletedPolicy {
    static let retentionDays = 30

    static func daysRemaining(deletedAt: Date, now: Date = .now) -> Int {
        let expiry = deletedAt.addingTimeInterval(TimeInterval(retentionDays * 24 * 60 * 60))
        return max(0, Int(ceil(expiry.timeIntervalSince(now) / (24 * 60 * 60))))
    }
}

/// 最近删除网格（图库右上菜单以 sheet 打开）。
struct RecentlyDeletedPhotosView: View {
    private struct ViewerTarget: Identifiable, Hashable {
        let id: String
    }

    private enum BulkAction {
        case recover([String])
        case delete([String])
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var viewerTarget: ViewerTarget?
    @State private var pendingAction: BulkAction?
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var photos: [PhotoRecord] { library.recentlyDeletedPhotos }

    /// 批量操作对象：有选中只处理选中，否则为全部（全部恢复 / 全部删除）。
    private var actionIDs: [String] {
        let all = photos.map(\.id)
        return selectedIDs.isEmpty ? all : all.filter { selectedIDs.contains($0) }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("gallery.recentlyDeleted")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if isSelecting && !photos.isEmpty { selectionBar }
                }
                .navigationDestination(item: $viewerTarget) { target in
                    RecentlyDeletedPhotoViewer(initialID: target.id)
                }
                .confirmationDialog(
                    "gallery.recentlyDeleted",
                    isPresented: Binding(get: { pendingAction != nil },
                                         set: { if !$0 { pendingAction = nil } }),
                    titleVisibility: .hidden,
                    presenting: pendingAction
                ) { action in
                    switch action {
                    case .delete(let ids):
                        Button("gallery.deletePhotos \(ids.count)", role: .destructive) { perform(action) }
                            .accessibilityIdentifier("recentlyDeleted.bulkDeleteConfirm")
                    case .recover(let ids):
                        Button("recentlyDeleted.recoverPhotos \(ids.count)") { perform(action) }
                            .accessibilityIdentifier("recentlyDeleted.bulkRecoverConfirm")
                    }
                } message: { action in
                    switch action {
                    case .delete: Text("recentlyDeleted.deleteWarning")
                    case .recover: Text("recentlyDeleted.recoverHint")
                    }
                }
                .task {
                    do { try await library.purgeExpiredDeleted() }
                    catch { errorMessage = error.localizedDescription }
                }
                .onChange(of: photos.map(\.id)) { _, ids in
                    selectedIDs.formIntersection(ids)
                    if ids.isEmpty { isSelecting = false }
                }
                .alert("gallery.error", isPresented: Binding(
                    get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
                )) { Button("common.done") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
        }
    }

    // MARK: - 网格

    @ViewBuilder
    private var content: some View {
        if photos.isEmpty {
            ContentUnavailableView {
                Label("gallery.recentlyDeletedEmpty", systemImage: "trash")
            } description: {
                Text("recentlyDeleted.explainer")
            }
        } else {
            ScrollView {
                Text("recentlyDeleted.explainer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 2)], spacing: 2) {
                    ForEach(photos, id: \.id) { photo in
                        cell(for: photo)
                    }
                }
            }
        }
    }

    private func cell(for photo: PhotoRecord) -> some View {
        let isSelected = selectedIDs.contains(photo.id)
        let days = photo.deletedAt.map { RecentlyDeletedPolicy.daysRemaining(deletedAt: $0) }
            ?? RecentlyDeletedPolicy.retentionDays
        return Button {
            if isSelecting {
                toggleSelection(photo.id)
            } else {
                viewerTarget = ViewerTarget(id: photo.id)
            }
        } label: {
            Color(.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    NormalPhotoImage(record: photo, maxPixelSize: 300, contentMode: .fill)
                }
                .clipped()
                .overlay(alignment: .bottom) { DaysRemainingBadge(days: days) }
                .overlay {
                    if isSelecting && isSelected {
                        Color.white.opacity(0.25)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        SelectionMark(isSelected: isSelected)
                            .padding(6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text((photo.takenAt ?? photo.createdAt)
            .formatted(date: .abbreviated, time: .shortened)))
        .accessibilityValue(Text("gallery.daysRemaining \(days)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("recentlyDeleted.photoCell")
    }

    // MARK: - 选择

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward")
            }
            .accessibilityLabel("common.back")
            .accessibilityIdentifier("gallery.recentlyDeletedBack")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !photos.isEmpty {
                Button(isSelecting ? LocalizedStringKey("common.cancel")
                                   : LocalizedStringKey("recentlyDeleted.select")) {
                    withAnimation(.snappy(duration: 0.2)) {
                        isSelecting.toggle()
                        selectedIDs.removeAll()
                    }
                }
                .disabled(isWorking)
                .accessibilityIdentifier("recentlyDeleted.select")
            }
        }
    }

    private var selectionBar: some View {
        HStack {
            Button(role: .destructive) {
                pendingAction = .delete(actionIDs)
            } label: {
                Text(selectedIDs.isEmpty ? LocalizedStringKey("recentlyDeleted.deleteAll")
                                         : LocalizedStringKey("gallery.delete"))
            }
            .accessibilityIdentifier("recentlyDeleted.bulkDelete")

            Spacer(minLength: 12)
            Group {
                if selectedIDs.isEmpty {
                    Text("recentlyDeleted.selectItems")
                } else {
                    Text("recentlyDeleted.selectedCount \(selectedIDs.count)")
                }
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 12)

            Button {
                pendingAction = .recover(actionIDs)
            } label: {
                Text(selectedIDs.isEmpty ? LocalizedStringKey("recentlyDeleted.recoverAll")
                                         : LocalizedStringKey("gallery.restore"))
            }
            .accessibilityIdentifier("recentlyDeleted.bulkRecover")
        }
        .disabled(isWorking)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func perform(_ action: BulkAction) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch action {
                case .recover(let ids): try await library.restore(photoIDs: ids)
                case .delete(let ids): try await library.deletePermanently(photoIDs: ids)
                }
                selectedIDs.removeAll()
                isSelecting = false
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// 格子底部的「N 天」（系统相册同为短格式）：渐变压暗保证白字在任何照片上可读。
private struct DaysRemainingBadge: View {
    let days: Int

    var body: some View {
        Text("recentlyDeleted.daysShort \(days)")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 5)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                       startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }
}

/// 多选态的勾选圈（系统相册右上角样式）。
private struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.black.opacity(0.25)))
            Circle()
                .strokeBorder(.white, lineWidth: 1.5)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.25), radius: 1.5)
        .accessibilityHidden(true)
    }
}

/// 最近删除里的大图：左右翻看，底栏「删除」（永久，先确认）与「恢复」。
struct RecentlyDeletedPhotoViewer: View {
    let initialID: String

    @Environment(\.dismiss) private var dismiss
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var selectedID: String
    @State private var showDeleteConfirm = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var photos: [PhotoRecord] { library.recentlyDeletedPhotos }
    private var current: PhotoRecord? { photos.first { $0.id == selectedID } }

    init(initialID: String) {
        self.initialID = initialID
        _selectedID = State(initialValue: initialID)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $selectedID) {
                ForEach(photos, id: \.id) { photo in
                    NormalPhotoImage(record: photo, maxPixelSize: 1600, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .accessibilityIdentifier("recentlyDeleted.detailImage")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { title }
        }
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .environment(\.colorScheme, .dark)
        .confirmationDialog("gallery.permanentDeleteTitle", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("gallery.permanentDelete", role: .destructive) { deleteCurrent() }
                .accessibilityIdentifier("recentlyDeleted.deleteConfirm")
        } message: {
            Text("gallery.permanentDeleteHint")
        }
        .alert("gallery.error", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("common.done") { errorMessage = nil } } message: { Text(errorMessage ?? "") }
    }

    @ViewBuilder
    private var title: some View {
        if let current {
            VStack(spacing: 1) {
                Text((current.takenAt ?? current.createdAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.headline)
                    .lineLimit(1)
                if let deletedAt = current.deletedAt {
                    Text("gallery.daysRemaining \(RecentlyDeletedPolicy.daysRemaining(deletedAt: deletedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var actionBar: some View {
        HStack {
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Text("gallery.delete")
            }
            .accessibilityIdentifier("recentlyDeleted.delete")
            Spacer()
            Button {
                recoverCurrent()
            } label: {
                Text("gallery.restore")
            }
            .accessibilityIdentifier("recentlyDeleted.restore")
        }
        .font(.body.weight(.semibold))
        .disabled(isWorking || current == nil)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }

    private func recoverCurrent() {
        guard let id = current?.id, !isWorking else { return }
        let index = photos.firstIndex { $0.id == id }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await library.restore(photoID: id)
                showNext(after: index)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteCurrent() {
        guard let id = current?.id, !isWorking else { return }
        let index = photos.firstIndex { $0.id == id }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await library.deletePermanently(photoID: id)
                showNext(after: index)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// 对齐系统相册：恢复或删除后留在浏览态切到下一张，末张则上一张，没有剩余才回网格。
    private func showNext(after index: Int?) {
        guard let next = NormalPhotoDetailView.nextID(afterDeleting: index,
                                                     remainingIDs: photos.map(\.id)) else {
            dismiss()
            return
        }
        selectedID = next
    }
}
