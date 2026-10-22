//
//  SyncStoreTests.swift
//  IFC CamTests
//
//  同步簿记（SyncStore / GRDB）验证：对象 upsert/查询/状态分组/移除，
//  sync_meta 键值，deviceOrigin 持久稳定。临时目录 + 用后清理（同 RollLibraryTests 纪律）。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("同步簿记")
struct SyncStoreTests {

    private struct Rig {
        let root: URL
        let store: SyncStore
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-sync-store", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try Rig(root: root, store: SyncStore(directory: root))
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private func record(uuid: String, localKey: String, status: String = "pending",
                        version: Int = 0, hash: String = "h") -> SyncObjectRecord {
        SyncObjectRecord(uuid: uuid, kind: "photo", localKey: localKey, version: version,
                         contentHash: hash, byteSize: 10, pendingTombstone: false,
                         status: status, deviceOrigin: "devA", syncedAt: nil)
    }

    @Test("upsert 后可按 uuid 与 localKey 取回；同键再写覆盖")
    func upsertAndFetch() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        try rig.store.upsert(record(uuid: "u1", localKey: "film:p1"))
        #expect(try rig.store.object(uuid: "u1")?.localKey == "film:p1")
        #expect(try rig.store.object(localKey: "film:p1")?.uuid == "u1")
        // 覆盖写：状态与版本更新
        try rig.store.upsert(record(uuid: "u1", localKey: "film:p1", status: "uploaded", version: 2))
        #expect(try rig.store.object(uuid: "u1")?.status == "uploaded")
        #expect(try rig.store.object(uuid: "u1")?.version == 2)
        #expect(try rig.store.allObjects().count == 1)
    }

    @Test("按状态分组（保存状态可见）与移除")
    func statusFilterAndRemove() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        try rig.store.upsert(record(uuid: "u1", localKey: "k1", status: "uploaded"))
        try rig.store.upsert(record(uuid: "u2", localKey: "k2", status: "failed"))
        try rig.store.upsert(record(uuid: "u3", localKey: "k3", status: "uploaded"))
        #expect(try rig.store.objects(status: "uploaded").map(\.uuid) == ["u1", "u3"])
        #expect(try rig.store.objects(status: "failed").map(\.uuid) == ["u2"])
        try rig.store.remove(uuid: "u1")
        #expect(try rig.store.object(uuid: "u1") == nil)
        #expect(try rig.store.allObjects().count == 2)
    }

    @Test("meta 键值读写与覆盖")
    func metaKV() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        #expect(try rig.store.meta("cursor") == nil)
        try rig.store.setMeta("cursor", value: "41")
        try rig.store.setMeta("cursor", value: "42")
        #expect(try rig.store.meta("cursor") == "42")
    }

    @Test("deviceOrigin 首次生成后稳定，重开库不变")
    func deviceOriginStable() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let first = try rig.store.deviceOrigin()
        let second = try rig.store.deviceOrigin()
        #expect(first == second)
        #expect(!first.isEmpty)
        // 重开（同目录新实例）：同一来源 id
        let reopened = try SyncStore(directory: rig.root)
        #expect(try reopened.deviceOrigin() == first)
    }
}
