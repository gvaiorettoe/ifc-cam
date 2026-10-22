//
//  MemoryStoreTests.swift
//  IFC CamTests
//
//  回忆六件套 ②③：持久化记录 + 状态位 + 手动回忆 CRUD。
//  ① 候选物化：refresh 插入新候选、更新成员，seenAt/isSaved/createdAt 绝不被重算重置
//  ② seenAt 只写一次（首次浮现）；isSaved 往返切换
//  ③ 候选消失（照片池变化）→ 生成类记录删除；被收藏的保留；手动回忆永不受 refresh 影响
//  ④ 手动回忆：建/改名/删除/增删照片；空成员拒建、删到空拒删最后一张；越权操作生成类抛 notManual
//  ⑤ 成员剪枝：照片从库里消失后读取不再引用
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("回忆持久化与手动 CRUD")
struct MemoryStoreTests {

    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let store: MemoryStore
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-memory-store", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photoStore = try PhotoStore(directory: root)
        return try Rig(root: root, photoStore: photoStore, store: MemoryStore(photoStore: photoStore))
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private func photo(_ rig: Rig, _ index: Int, at: Date) throws -> PhotoRecord {
        try rig.photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: index), takenAt: at)
    }

    private var day1: Date { Date(timeIntervalSince1970: 1_700_000_000) }
    private var day2: Date { Date(timeIntervalSince1970: 1_700_086_400) }

    private var candidates: [MemoryCandidate] {
        [
            MemoryCandidate(id: "day:2023-11-14", kind: .day, day: day1, photoIDs: []),
            MemoryCandidate(id: "otd:2022-11-14", kind: .onThisDay, day: day1, photoIDs: []),
        ]
    }

    // MARK: - ① 物化与状态保留

    @Test("refresh 物化候选；二次 refresh 更新成员但 seenAt/isSaved/createdAt 原样保留")
    func refreshNeverWipesUserState() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let p1 = try photo(rig, 1, at: day1)
        let p2 = try photo(rig, 2, at: day1)
        var cands = candidates
        cands[0].photoIDs = [p1.id]

        try rig.store.refreshCandidates(cands) { $0 }
        try rig.store.markSeen(id: "day:2023-11-14")
        try rig.store.setSaved(id: "day:2023-11-14", true)
        let first = try #require(try rig.store.record("day:2023-11-14"))
        #expect(first.seenAt != nil && first.isSaved)

        // 重算：成员变化（加 p2），用户状态不动
        cands[0].photoIDs = [p1.id, p2.id]
        try rig.store.refreshCandidates(cands) { $0 }
        let second = try #require(try rig.store.record("day:2023-11-14"))
        #expect(second.photoIDs == [p1.id, p2.id])
        #expect(second.seenAt == first.seenAt)
        #expect(second.isSaved)
        #expect(second.createdAt == first.createdAt)
    }

    // MARK: - ② 状态位

    @Test("seenAt 首次浮现写一次不再变；isSaved 往返")
    func stateBits() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        try rig.store.refreshCandidates(candidates) { $0 }

        try rig.store.markSeen(id: "day:2023-11-14")
        let seen1 = try rig.store.record("day:2023-11-14")?.seenAt
        try rig.store.markSeen(id: "day:2023-11-14")
        #expect(try rig.store.record("day:2023-11-14")?.seenAt == seen1)
        #expect(try rig.store.record("otd:2022-11-14")?.seenAt == nil)

        try rig.store.setSaved(id: "otd:2022-11-14", true)
        #expect(try rig.store.record("otd:2022-11-14")?.isSaved == true)
        try rig.store.setSaved(id: "otd:2022-11-14", false)
        #expect(try rig.store.record("otd:2022-11-14")?.isSaved == false)
    }

    // MARK: - ③ 候选消失与用户态保护

    @Test("候选消失：未收藏的生成类记录删除；被收藏的保留；手动回忆不受 refresh 影响")
    func disappearingCandidates() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let p1 = try photo(rig, 1, at: day1)
        try rig.store.refreshCandidates(candidates) { $0 }
        try rig.store.setSaved(id: "otd:2022-11-14", true)
        let manual = try rig.store.createManual(title: "手动", photoIDs: [p1.id])

        // 重算为空（照片池清空语义）
        try rig.store.refreshCandidates([]) { $0 }
        #expect(try rig.store.record("day:2023-11-14") == nil)
        #expect(try rig.store.record("otd:2022-11-14") != nil)   // 收藏保留
        #expect(try rig.store.record(manual.id) != nil)          // 手动不动
    }

    // MARK: - ④ 手动 CRUD

    @Test("手动回忆：建/改名/增删照片/删除；空成员拒建；删到空拒删；生成类越权抛 notManual")
    func manualCRUD() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let p1 = try photo(rig, 1, at: day1)
        let p2 = try photo(rig, 2, at: day2)
        let p3 = try photo(rig, 3, at: day2)

        #expect(throws: MemoryStoreError.emptyPhotos) {
            try rig.store.createManual(title: "空", photoIDs: [])
        }

        let record = try rig.store.createManual(title: "海边", photoIDs: [p1.id])
        #expect(record.kind == "manual" && record.seenAt != nil)  // 用户建的即已见

        try rig.store.rename(id: record.id, title: "海边两日")
        #expect(try rig.store.record(record.id)?.title == "海边两日")

        try rig.store.addPhotos(id: record.id, [p2.id, p1.id])   // 重复 id 去重
        #expect(try rig.store.record(record.id)?.photoIDs == [p1.id, p2.id])

        #expect(throws: MemoryStoreError.emptyPhotos) {
            try rig.store.removePhotos(id: record.id, [p1.id, p2.id])
        }
        try rig.store.removePhotos(id: record.id, [p1.id])
        #expect(try rig.store.record(record.id)?.photoIDs == [p2.id])

        // 生成类记录不可手动改/删
        try rig.store.refreshCandidates(candidates) { $0 }
        #expect(throws: MemoryStoreError.notManual) {
            try rig.store.rename(id: "day:2023-11-14", title: "x")
        }
        #expect(throws: MemoryStoreError.notManual) {
            try rig.store.delete(id: "day:2023-11-14")
        }
        #expect(throws: MemoryStoreError.notManual) {
            try rig.store.addPhotos(id: "day:2023-11-14", [p3.id])
        }

        try rig.store.delete(id: record.id)
        #expect(try rig.store.record(record.id) == nil)
    }

    // MARK: - ⑤ 剪枝

    @Test("读取按现存照片剪枝：成员全失的记录不再出现")
    func pruning() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let p1 = try photo(rig, 1, at: day1)
        var cands = candidates
        cands[0].photoIDs = [p1.id]
        try rig.store.refreshCandidates(cands) { $0 }

        #expect(try rig.store.visibleRecords(existingPhotoIDs: [p1.id]).count == 1)
        // day 记录有成员；otd 成员为空被剪
        #expect(try rig.store.visibleRecords(existingPhotoIDs: [p1.id]).map(\.id) == ["day:2023-11-14"])
        #expect(try rig.store.visibleRecords(existingPhotoIDs: []).isEmpty)
    }
}
