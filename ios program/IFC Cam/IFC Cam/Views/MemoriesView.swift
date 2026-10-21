//
//  MemoriesView.swift
//  IFC Cam
//
//  回忆列表与详情（Web /memories 的原生对应，按日分组基线）。
//  封面与原图都从 NormalPhotoLibrary 实时重建，不改原图、不引入网络服务。
//  详情支持组内翻页、文字/贴图记录与历史；右上角可进入限定范围的照片详情。
//

import SwiftUI

struct MemoriesView: View {
    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(\.locale) private var locale

    private var groups: [MemoryGroup] {
        MemoryGrouper.groups(from: library.photos)
    }

    var body: some View {
        Group {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label("noMemories", systemImage: "photo.on.rectangle.angled")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(groups) { group in
                            NavigationLink(value: AppRoute.memoryDetail(group.id)) {
                                MemoryGroupCard(group: group, locale: locale)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("memories.group.\(group.id)")
                        }
                    }
                    .padding()
                }
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle("memories")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 回忆组卡片（Web .memory-card：1.55 宽高比、封面满幅、底部渐变压字）。
private struct MemoryGroupCard: View {
    let group: MemoryGroup
    let locale: Locale

    var body: some View {
        NormalPhotoImage(record: group.photos[0], maxPixelSize: 720)
            .aspectRatio(1.55, contentMode: .fit)
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.day.formatted(
                        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
                    ))
                    .font(.title3.weight(.semibold))
                    Text("memories.photoCount \(group.photos.count)")
                        .font(.caption)
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .padding(18)
            }
            .clipShape(.rect(cornerRadius: 17))
            .accessibilityElement(children: .combine)
    }
}

/// 回忆详情：从库里实时解析该组（拍摄/换滤镜后口径始终一致），
/// 组不存在（如照片被清理）时回到空态而不是死页。
struct MemoryDetailView: View {
    let groupID: String

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.locale) private var locale

    @State private var selectedPhotoID = ""
    @State private var draftText = ""
    @State private var customSticker = ""
    @State private var selectedStickers: [String] = []
    @State private var isSaving = false
    @State private var saveError: String?

    private var group: MemoryGroup? {
        MemoryGrouper.groups(from: library.photos).first { $0.id == groupID }
    }

    private var selectedPhoto: PhotoRecord? {
        group?.photos.first { $0.id == selectedPhotoID } ?? group?.photos.first
    }

    private var selectedIndex: Int {
        group?.photos.firstIndex { $0.id == selectedPhoto?.id } ?? 0
    }

    private var entries: [MemoryEntry] {
        guard let selectedPhoto else { return [] }
        return library.memoryEntriesByPhotoID[selectedPhoto.id] ?? []
    }

    var body: some View {
        Group {
            if let group, selectedPhoto != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        photoStage(group)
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
        .navigationTitle(group.map { title(for: $0.day) } ?? String(localized: "memories"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let group, let selectedPhoto {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        NormalPhotoDetailView(photoID: selectedPhoto.id, photoIDs: group.photos.map(\.id))
                    } label: {
                        Image(systemName: "photo")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("gallery.photos")
                }
            }
        }
        .onAppear {
            if selectedPhotoID.isEmpty {
                selectedPhotoID = group?.photos.first?.id ?? ""
            }
        }
        .onChange(of: selectedPhotoID) { _, _ in
            draftText = ""
            customSticker = ""
            selectedStickers = []
        }
        .alert("memorySaveFailed", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("common.done") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func title(for day: Date) -> String {
        day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    private func photoStage(_ group: MemoryGroup) -> some View {
        VStack(spacing: 10) {
            TabView(selection: $selectedPhotoID) {
                ForEach(group.photos, id: \.id) { photo in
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
                Text(verbatim: "\(selectedIndex + 1) / \(group.photos.count)")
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
                .disabled(selectedIndex >= group.photos.count - 1)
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
        guard let group else { return }
        let target = selectedIndex + offset
        guard group.photos.indices.contains(target) else { return }
        selectedPhotoID = group.photos[target].id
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
                    memoryID: groupID,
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
    .environment(AppSettings())
}
