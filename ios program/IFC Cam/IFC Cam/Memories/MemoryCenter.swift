//
//  MemoryCenter.swift
//  IFC Cam
//
//  回忆会话层（回忆六件套的视图入口）：持有 MemoryStore（持久化记录 + 状态位），
//  从 NormalPhotoLibrary 的照片池重算候选并物化（refresh 只更新候选、不动用户状态）。
//  输入池 = 普通模式照片（决策 #30：拍摄中/冲扫中胶卷内容永不进入回忆）；
//  已成片卷照片的汇入适配器属后续专项（渲染路径分离，见任务汇报）。
//

import Foundation

@MainActor
@Observable
final class MemoryCenter {

    private let library: NormalPhotoLibrary
    private let store: MemoryStore?

    /// 当前可见回忆（按现存照片剪枝后仍有成员）。
    private(set) var memories: [MemoryRecord] = []

    init(library: NormalPhotoLibrary) {
        self.library = library
        self.store = library.store.flatMap { try? MemoryStore(photoStore: $0) }
    }

    // MARK: - 分区

    var onThisDay: [MemoryRecord] {
        memories.filter { $0.kind == "onThisDay" }
    }

    var manual: [MemoryRecord] {
        memories.filter { $0.kind == "manual" }.sorted { $0.createdAt > $1.createdAt }
    }

    var dayGroups: [MemoryRecord] {
        memories.filter { $0.kind == "day" }.sorted { $0.day > $1.day }
    }

    // MARK: - 重算与物化

    /// 从照片池重算候选（按日 + 那年今日）并物化；用户状态位（seenAt/isSaved）不动。
    func refresh(today: Date = .now) {
        guard let store else { return }
        let photos = library.photos
        let candidates = MemoryCandidates.dayGroups(photos: photos, today: today)
            + MemoryCandidates.onThisDay(photos: photos, today: today)
        try? store.refreshCandidates(candidates) { id in id }
        reload()
    }

    func reload() {
        guard let store else {
            memories = []
            return
        }
        let existing = Set(library.photos.map(\.id))
        memories = (try? store.visibleRecords(existingPhotoIDs: existing)) ?? []
    }

    func record(_ id: String) -> MemoryRecord? {
        memories.first { $0.id == id }
    }

    /// 解析成员照片（保持记录内顺序；丢失的照片读取时已剪枝）。
    func photos(for record: MemoryRecord) -> [PhotoRecord] {
        let byID = Dictionary(uniqueKeysWithValues: library.photos.map { ($0.id, $0) })
        return record.photoIDs.compactMap { byID[$0] }
    }

    // MARK: - 状态位

    /// 首次浮现（卡片在列表中展示即记一次；重复不刷新）。状态位不进列表展示，不重载列表。
    func markSeen(_ id: String) {
        try? store?.markSeen(id: id)
    }

    func toggleSaved(_ id: String) {
        guard let record = record(id) else { return }
        try? store?.setSaved(id: id, !record.isSaved)
        reload()
    }

    // MARK: - 手动回忆（② CRUD）

    @discardableResult
    func createManual(title: String, photoIDs: [String]) -> MemoryRecord? {
        guard let record = try? store?.createManual(title: title, photoIDs: photoIDs) else { return nil }
        reload()
        return record
    }

    func renameManual(id: String, title: String) {
        try? store?.rename(id: id, title: title)
        reload()
    }

    func deleteManual(id: String) {
        try? store?.delete(id: id)
        reload()
    }

    func addPhotos(to id: String, _ ids: [String]) {
        try? store?.addPhotos(id: id, ids)
        reload()
    }

    func removePhotos(from id: String, _ ids: [String]) {
        try? store?.removePhotos(id: id, ids)
        reload()
    }
}
