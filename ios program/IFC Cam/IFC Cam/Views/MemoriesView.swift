//
//  MemoriesView.swift
//  IFC Cam
//
//  回忆列表与详情（回忆六件套的视图层）：
//  列表分区——那年今日 / 我的回忆（手动）/ 往日时光（按日）；
//  回忆为持久化记录（MemoryStore），seenAt 首浮现与 isSaved 收藏状态位随记录走；
//  详情（按日/那年今日）沿用组内翻页 + 文字/贴图记录布局，新增收藏切换与 Ken Burns 幻灯片入口；
//  手动回忆详情支持改名/删除/增删照片（② CRUD）。
//  决策 #30：照片池只含普通模式照片；拍摄中/冲扫中胶卷内容永不进回忆。
//

import SwiftUI

struct MemoriesView: View {
    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(MemoryCenter.self) private var center
    @Environment(\.locale) private var locale

    @State private var showCreatePicker = false

    var body: some View {
        Group {
            if center.memories.isEmpty {
                ContentUnavailableView {
                    Label("noMemories", systemImage: "photo.on.rectangle.angled")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        section(title: "memory.sectionOnThisDay", records: center.onThisDay)
                        section(title: "memory.sectionManual", records: center.manual)
                        section(title: "memory.sectionDays", records: center.dayGroups)
                    }
                    .padding()
                }
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle("memories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 不给图标加 44pt 外框：系统会再包一圈内边距，圆变椭圆（见 TopBarButtons.swift）
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreatePicker = true } label: {
                    Label("memory.create", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("memory.create")
            }
        }
        .sheet(isPresented: $showCreatePicker) {
            MemoryPhotoPickerSheet(title: "memory.create") { ids in
                guard let record = center.createManual(
                    title: String(localized: "memory.manualDefault"), photoIDs: ids)
                else { return }
                _ = record
            }
            .environment(library)
        }
        .task { center.refresh() }
    }

    @ViewBuilder
    private func section(title: LocalizedStringKey, records: [MemoryRecord]) -> some View {
        if !records.isEmpty {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            // iPhone 单列；iPad 自动多列，卡片不会被拉成整屏宽的大卡
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                ForEach(records) { record in
                    NavigationLink(value: AppRoute.memoryDetail(record.id)) {
                        MemoryRecordCard(
                            record: record,
                            cover: center.photos(for: record).first,
                            locale: locale
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("memories.group.\(record.id)")
                    .onAppear { center.markSeen(record.id) }
                }
            }
        }
    }
}

/// 回忆卡（沿用 .memory-card 口径：1.55 宽高比、封面满幅裁切、底部渐变压字）。
/// 卡片比例由底层的 Color.clear 决定，封面只作 overlay 填满后裁掉。此前封面自己决定卡片尺寸，
/// 竖图会把卡片撑成大半屏高的竖卡（2026-11-12 真机反馈「太大了」）。
private struct MemoryRecordCard: View {
    let record: MemoryRecord
    let cover: PhotoRecord?
    let locale: Locale

    var body: some View {
        Color.clear
            .aspectRatio(1.55, contentMode: .fit)
            .overlay {
                if let cover {
                    NormalPhotoImage(record: cover, maxPixelSize: 720)
                } else {
                    Rectangle().fill(Color(.tertiarySystemFill))
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                    Text("memories.photoCount \(record.photoIDs.count)")
                        .font(.caption)
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .padding(18)
            }
            .overlay(alignment: .topTrailing) {
                if record.isSaved {
                    Image(systemName: "bookmark.fill")
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(14)
                }
            }
            .clipShape(.rect(cornerRadius: 17))
            // 裁掉的封面溢出部分不再接收点按，只有卡片本身可点
            .contentShape(.rect(cornerRadius: 17))
            .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch record.kind {
        case "onThisDay":
            let year = Calendar.current.component(.year, from: record.day)
            return String(localized: "memory.onThisDayTitle \(year)")
        case "manual":
            return record.title
        default:
            return record.day.formatted(
                Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
        }
    }
}

/// 回忆详情分发：手动回忆走 CRUD 详情；生成类（按日/那年今日）沿用翻页详情。
struct MemoryDetailView: View {
    let groupID: String

    @Environment(MemoryCenter.self) private var center

    var body: some View {
        if let record = center.record(groupID) {
            if record.kind == "manual" {
                ManualMemoryDetailView(recordID: record.id)
            } else {
                GeneratedMemoryDetailView(record: record)
            }
        } else {
            ContentUnavailableView {
                Label("noMemories", systemImage: "photo.on.rectangle.angled")
            }
            .navigationTitle("memories")
        }
    }
}

/// 生成类回忆详情：原有翻页 + 文字/贴图记录布局；新增收藏切换与幻灯片入口。
private struct GeneratedMemoryDetailView: View {
    let record: MemoryRecord

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(MemoryCenter.self) private var center
    @Environment(AppSettings.self) private var settings
    @Environment(\.locale) private var locale

    @State private var selectedPhotoID = ""
    @State private var draftText = ""
    @State private var customSticker = ""
    @State private var selectedStickers: [String] = []
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var showSlideshow = false

    private var photos: [PhotoRecord] {
        center.photos(for: record)
    }

    private var selectedPhoto: PhotoRecord? {
        photos.first { $0.id == selectedPhotoID } ?? photos.first
    }

    private var selectedIndex: Int {
        photos.firstIndex { $0.id == selectedPhoto?.id } ?? 0
    }

    private var entries: [MemoryEntry] {
        guard let selectedPhoto else { return [] }
        return library.memoryEntriesByPhotoID[selectedPhoto.id] ?? []
    }

    var body: some View {
        Group {
            if !photos.isEmpty, selectedPhoto != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        photoStage
                        composer
                        history
                    }
                    .padding()
                }
            } else {
                ContentUnavailableView {
                    Label("noMemories", systemImage: "photo.on.rectangle.angled")
                }
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 三个图标键各自成 44pt 圆，不并成一条胶囊、不加外框（见 TopBarButtons.swift）
            // 幻灯片（Ken Burns，⑥）：≥2 张可播
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSlideshow = true
                } label: {
                    Label("memory.slideshow", systemImage: "play.rectangle")
                        .labelStyle(.iconOnly)
                }
                .disabled(photos.count < 2)
                .accessibilityIdentifier("memory.slideshow")
            }
            TopBarCircleSpacer()
            // 收藏状态位（③ isSaved）
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    center.toggleSaved(record.id)
                } label: {
                    Label("memory.saveMemory", systemImage: record.isSaved ? "bookmark.fill" : "bookmark")
                        .labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("memory.saveMemory")
            }
            if let selectedPhoto {
                TopBarCircleSpacer()
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        NormalPhotoDetailView(photoID: selectedPhoto.id, photoIDs: photos.map(\.id))
                    } label: {
                        Label("gallery.photos", systemImage: "photo")
                            .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showSlideshow) {
            MemorySlideshowView(photos: photos)
                .environment(library)
        }
        .onAppear {
            center.markSeen(record.id)
            if selectedPhotoID.isEmpty {
                selectedPhotoID = photos.first?.id ?? ""
            }
        }
        .onChange(of: selectedPhotoID) { _, _ in
            draftText = ""
            customSticker = ""
            selectedStickers = []
        }
        .confirmationDialog("memorySaveFailed", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        ), titleVisibility: .visible) {
            Button("common.done") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private var title: String {
        if record.kind == "onThisDay" {
            let year = Calendar.current.component(.year, from: record.day)
            return String(localized: "memory.onThisDayTitle \(year)")
        }
        return record.day.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    private var photoStage: some View {
        VStack(spacing: 10) {
            TabView(selection: $selectedPhotoID) {
                ForEach(photos, id: \.id) { photo in
                    NormalPhotoImage(record: photo, maxPixelSize: 1200, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.black)
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(maxWidth: .infinity)
            .aspectRatio(4 / 5, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 18))

            HStack {
                Button {
                    selectPhoto(offset: -1)
                } label: {
                    Label("previous", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
                .disabled(selectedIndex == 0)
                .accessibilityIdentifier("memory.previous")
                Text(verbatim: "\(selectedIndex + 1) / \(photos.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Button {
                    selectPhoto(offset: 1)
                } label: {
                    Label("next", systemImage: "chevron.right")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
                .disabled(selectedIndex >= photos.count - 1)
                .accessibilityIdentifier("memory.next")
            }
            .buttonStyle(.plain)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("writeMemory")
                .font(.headline)
            TextEditor(text: $draftText)
                .frame(minHeight: 96)
                .padding(8)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(uiColor: .separator), lineWidth: 1)
                }
                .overlay(alignment: .topLeading) {
                    if draftText.isEmpty {
                        Text("memoryTextHint")
                            .foregroundStyle(.tertiary)
                            .padding(16)
                            .allowsHitTesting(false)
                    }
                }
                .onChange(of: draftText) { _, value in
                    if value.count > 500 { draftText = String(value.prefix(500)) }
                }

            if !selectedStickers.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(selectedStickers.indices, id: \.self) { index in
                        Button {
                            selectedStickers.remove(at: index)
                        } label: {
                            Text("\(selectedStickers[index]) ×")
                                .padding(.horizontal, 10)
                                .frame(minHeight: 35)
                                .background(Color(.secondarySystemBackground), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("remove")
                    }
                }
            }

            Text("addEmoji")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 7)], spacing: 7) {
                ForEach(Self.stickerChoices, id: \.self) { sticker in
                    Button {
                        addSticker(sticker)
                    } label: {
                        Text(sticker)
                            .font(.title2)
                            .frame(width: 42, height: 42)
                            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedStickers.count >= 20)
                    .accessibilityLabel("addSticker")
                }
            }

            HStack(spacing: 8) {
                TextField("customStickerHint", text: $customSticker)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: customSticker) { _, value in
                        if value.count > 24 { customSticker = String(value.prefix(24)) }
                    }
                    .onSubmit(addCustomSticker)
                Button(action: addCustomSticker) {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                }
                .disabled(customSticker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedStickers.count >= 20)
                .accessibilityLabel("addSticker")
            }

            Button(action: save) {
                if isSaving {
                    ProgressView()
                } else {
                    Text("saveMemory")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(settings.accent.color)
            .disabled(isSaving || (draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedStickers.isEmpty))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("memory.save")
        }
        .padding(.top, 4)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("pastMemories")
                .font(.headline)
            if entries.isEmpty {
                Text("noMemoryEntries")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    MemoryEntryCard(entry: entry, locale: locale)
                }
            }
        }
    }

    private func selectPhoto(offset: Int) {
        let target = selectedIndex + offset
        guard photos.indices.contains(target) else { return }
        selectedPhotoID = photos[target].id
    }

    private func addSticker(_ value: String) {
        guard selectedStickers.count < 20 else { return }
        selectedStickers.append(value)
    }

    private func addCustomSticker() {
        let value = customSticker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        addSticker(value)
        customSticker = ""
    }

    private func save() {
        guard let selectedPhoto else { return }
        isSaving = true
        Task {
            do {
                _ = try await library.addMemoryEntry(
                    to: selectedPhoto.id,
                    memoryID: record.id,
                    text: draftText,
                    stickers: selectedStickers
                )
                draftText = ""
                selectedStickers = []
                customSticker = ""
            } catch {
                saveError = String(localized: "memorySaveFailed")
            }
            isSaving = false
        }
    }

    private static let stickerChoices = ["❤️", "✨", "🌸", "☀️", "🎞️", "✈️", "🥹", "🌙", "🎉", "🌈", "🌊", "🌿", "⭐", "🫶", "🍀", "☕", "🎂", "🐈", "🏔️", "🌆", "💛", "📍", "🎵", "🧸"]
}

/// 手动回忆详情（② CRUD）：改名 / 删除 / 增删照片 / 幻灯片。
private struct ManualMemoryDetailView: View {
    let recordID: String

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(MemoryCenter.self) private var center
    @Environment(\.dismiss) private var dismiss

    @State private var editing = false
    @State private var showAddPhotos = false
    @State private var showRename = false
    @State private var showDeleteConfirm = false
    @State private var renameDraft = ""
    @State private var showSlideshow = false

    private var record: MemoryRecord? { center.record(recordID) }
    private var photos: [PhotoRecord] { record.map { center.photos(for: $0) } ?? [] }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                ForEach(photos, id: \.id) { photo in
                    ZStack(alignment: .topTrailing) {
                        NormalPhotoImage(record: photo, maxPixelSize: 360)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 8))
                        if editing {
                            Button {
                                center.removePhotos(from: recordID, [photo.id])
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.white, .red)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityIdentifier("memory.manual.remove")
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle(record?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 三个图标键各自成 44pt 圆（见 TopBarButtons.swift）
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSlideshow = true
                } label: {
                    Label("memory.slideshow", systemImage: "play.rectangle")
                        .labelStyle(.iconOnly)
                }
                .disabled(photos.count < 2)
            }
            TopBarCircleSpacer()
            // 编辑 ↔ 完成：铅笔 / 对勾图标（同胶卷档案页），不再用「编辑」「好了」文字胶囊
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing.toggle()
                } label: {
                    if editing {
                        ConfirmToolbarLabel()
                    } else {
                        Label("memory.edit", systemImage: "pencil")
                            .labelStyle(.iconOnly)
                    }
                }
                .accessibilityIdentifier("memory.manual.edit")
            }
            TopBarCircleSpacer()
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("memory.rename") {
                        renameDraft = record?.title ?? ""
                        showRename = true
                    }
                    Button("memory.addPhotos") { showAddPhotos = true }
                    Button("memory.delete", role: .destructive) { showDeleteConfirm = true }
                } label: {
                    // 玻璃圆本身就是圆形底，图标不再带圈
                    Image(systemName: "ellipsis")
                }
                .accessibilityIdentifier("memory.manual.menu")
            }
        }
        .fullScreenCover(isPresented: $showSlideshow) {
            MemorySlideshowView(photos: photos)
                .environment(library)
        }
        .sheet(isPresented: $showAddPhotos) {
            MemoryPhotoPickerSheet(title: "memory.addPhotos") { ids in
                center.addPhotos(to: recordID, ids)
            }
            .environment(library)
        }
        .alert("memory.rename", isPresented: $showRename) {
            TextField("memory.nameLabel", text: $renameDraft)
            Button("common.done") {
                let clean = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { center.renameManual(id: recordID, title: clean) }
            }
            Button("common.cancel", role: .cancel) {}
        }
        .confirmationDialog("memory.deleteConfirm", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("memory.delete", role: .destructive) {
                center.deleteManual(id: recordID)
                dismiss()
            }
            Button("common.cancel", role: .cancel) {}
        }
    }
}

/// 库内照片多选（手动回忆选照片：从 App 自己的照片库选，不开系统相册）。
struct MemoryPhotoPickerSheet: View {
    let title: LocalizedStringKey
    let onConfirm: ([String]) -> Void

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    ForEach(library.photos, id: \.id) { photo in
                        Button {
                            if selected.contains(photo.id) {
                                selected.remove(photo.id)
                            } else {
                                selected.insert(photo.id)
                            }
                        } label: {
                            NormalPhotoImage(record: photo, maxPixelSize: 240)
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(.rect(cornerRadius: 8))
                                .overlay {
                                    if selected.contains(photo.id) {
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.accentColor, lineWidth: 3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        // 保持库内时间序（新→旧 = library.photos 顺序）
                        onConfirm(library.photos.map(\.id).filter { selected.contains($0) })
                        dismiss()
                    } label: {
                        ConfirmToolbarLabel()
                    }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("memory.picker.confirm")
                }
            }
        }
    }
}

private struct MemoryEntryCard: View {
    let entry: MemoryEntry
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(entry.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)))
                .font(.caption)
                .foregroundStyle(.tint)
            Text("memoryEntryLabel")
                .font(.caption.weight(.semibold))
            if !entry.text.isEmpty {
                Text(entry.text)
                    .font(.subheadline)
            }
            if !entry.stickers.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 7)], alignment: .leading, spacing: 7) {
                    ForEach(entry.stickers, id: \.self) { sticker in
                        Text(sticker)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 34)
                            .background(Color(.tertiarySystemFill), in: .capsule)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 13))
    }
}

#Preview {
    NavigationStack {
        MemoriesView()
    }
    .environment(NormalPhotoLibrary())
    .environment(MemoryCenter(library: NormalPhotoLibrary()))
    .environment(AppSettings())
}
