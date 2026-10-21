//
//  MemoriesView.swift
//  IFC Cam
//
//  回忆列表与详情（Web /memories 的原生对应，按日分组基线）。
//  封面与原图都从 NormalPhotoLibrary 实时重建，不改原图、不引入网络服务。
//  详情复用 NormalPhotoDetailView，翻页范围限定为该组照片。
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

    var body: some View {
        if let group = MemoryGrouper.groups(from: library.photos).first(where: { $0.id == groupID }),
           let cover = group.photos.first {
            NormalPhotoDetailView(photoID: cover.id, photoIDs: group.photos.map(\.id))
        } else {
            ContentUnavailableView {
                Label("noMemories", systemImage: "photo.on.rectangle.angled")
            }
        }
    }
}

#Preview {
    NavigationStack {
        MemoriesView()
    }
    .environment(NormalPhotoLibrary())
}
