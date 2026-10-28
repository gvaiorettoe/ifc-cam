//
//  SyncEngineTests.swift
//  IFC CamTests
//
//  手动单选同步引擎验证（假 SyncServing 内存服务，不走网络）：
//  ① 可选集合：仅已成片卷（决策 #30），拍摄中/冲扫中排除；
//  ② 推送：未成片卷抛错；卷快照 + 引用原图/成片字节齐推，簿记 uploaded；
//  ③ 幂等：内容未变再推跳过；变更后版本 +1；
//  ④ 服务端冲突拒绝 → 簿记 failed；
//  ⑤ 删除：服务端落墓碑、本地映射移除；
//  ⑥ 换机恢复：计划排序（photo→rendered→roll）与过滤，应用后卷/帧/照片重建，
//     重导计划为空（幂等）。
//

import Foundation
import Testing
@testable import IFC_Cam

/// 内存假服务：实现契约 /sync/* 语义的最小集（上传全收、可脚本化拒绝、删除落墓碑）。
final class FakeSyncServer: SyncServing, @unchecked Sendable {
    struct Stored {
        var meta: SyncObjectMeta
        var bytes: Data
    }

    private(set) var objects: [String: Stored] = [:]
    private(set) var uploads: [SyncObjectMeta] = []
    private(set) var deletes: [(uuid: String, version: Int)] = []
    var rejectUUIDs: Set<String> = []

    func seed(_ meta: SyncObjectMeta, bytes: Data) {
        objects[meta.uuid] = Stored(meta: meta, bytes: bytes)
    }

    func manifest(since: Int?, accessToken: String) async throws -> [SyncObjectMeta] {
        objects.values.map(\.meta)
    }

    func upload(meta: SyncObjectMeta, rollMeta: Data?, bytes: Data, accessToken: String) async throws -> Bool {
        uploads.append(meta)
        if rejectUUIDs.contains(meta.uuid) { return false }
        objects[meta.uuid] = Stored(meta: meta, bytes: bytes)
        return true
    }

    func download(uuid: String, accessToken: String) async throws -> (meta: SyncObjectMeta, bytes: Data) {
        guard let stored = objects[uuid] else { throw CloudClientError.notFound }
        return (stored.meta, stored.bytes)
    }

    func delete(uuid: String, version: Int, accessToken: String) async throws {
        deletes.append((uuid, version))
        objects.removeValue(forKey: uuid)
    }
}

@Suite("同步引擎")
struct SyncEngineTests {

    private struct Rig {
        let root: URL
        let rollStore: RollStore
        let photoStore: PhotoStore
        let normalStore: PhotoStore
        let syncStore: SyncStore
        let engine: SyncEngine
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-sync-engine", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let photoStore = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let normalStore = try PhotoStore(directory: root.appendingPathComponent("normal", isDirectory: true))
        let syncStore = try SyncStore(directory: root.appendingPathComponent("sync", isDirectory: true))
        let engine = SyncEngine(rollStore: rollStore, photoStore: photoStore,
                                normalPhotoStore: normalStore, syncStore: syncStore)
        return Rig(root: root, rollStore: rollStore, photoStore: photoStore,
                   normalStore: normalStore, syncStore: syncStore, engine: engine)
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    /// 造一卷：指定状态；withContent 时含 1 帧真实照片 + 成片。
    @discardableResult
    private func makeRoll(_ rig: Rig, name: String, status: String, kind: String = "shot",
                          withContent: Bool = true) throws -> Int64 {
        let rollID = try rig.rollStore.insertRoll(
            Roll(name: name, filmID: nil, capacity: 36, status: status, kind: kind, halfMode: "full"))
        if withContent {
            let photo = try rig.photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: 7))
            var frame = Frame(rollID: rollID, seq: 1, photoID: photo.id, halfType: "full", halfSlot: "A", ev: 0)
            frame.renderedPath = try rig.rollStore.saveRendered(TestImageFactory.makeHEIF(index: 8))
            frame.renderStatus = "rendered"
            try rig.rollStore.insertFrame(frame)
        }
        return rollID
    }

    // MARK: - 选择

    @Test("可选卷仅已成片（含导入卷）；拍摄中/冲扫中排除（决策 #30）")
    func selectableRolls() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        try makeRoll(rig, name: "拍摄中", status: "shooting", withContent: false)
        try makeRoll(rig, name: "冲扫中", status: "developing", withContent: false)
        try makeRoll(rig, name: "已成片", status: "developed", withContent: false)
        try makeRoll(rig, name: "导入卷", status: "developed", kind: "imported", withContent: false)
        let names = try rig.engine.selectableRolls().map(\.name)
        #expect(names == ["已成片", "导入卷"])
    }

    @Test("普通模式照片全部可选")
    func selectableNormalPhotos() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        _ = try rig.normalStore.savePhoto(data: TestImageFactory.makeHEIF(index: 1))
        _ = try rig.normalStore.savePhoto(data: TestImageFactory.makeHEIF(index: 2))
        #expect(try rig.engine.selectableNormalPhotos().count == 2)
    }

    // MARK: - 推送

    @Test("未成片卷推送被拒（引擎侧二次拦截）")
    func pushUndevelopedRejected() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig, name: "拍摄中", status: "shooting")
        let server = FakeSyncServer()
        await #expect(throws: SyncEngineError.self) {
            _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                          server: server, accessToken: "t")
        }
        #expect(server.uploads.isEmpty)
    }

    @Test("推卷：原图/成片/快照三类对象齐上传，快照引用 uuid，簿记 uploaded")
    func pushRoll() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig, name: "成片卷", status: "developed")
        let server = FakeSyncServer()
        let results = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                                server: server, accessToken: "t")
        #expect(results.count == 3)  // photo + rendered + roll
        #expect(results.values.allSatisfy { $0 })
        let kinds = Set(server.uploads.map(\.kind))
        #expect(kinds == ["photo", "rendered", "roll"])
        // 快照可解码且帧引用了已上传的对象 uuid
        let rollMeta = server.uploads.first { $0.kind == "roll" }!
        let stored = server.objects[rollMeta.uuid]!
        let snapshot = try CloudCoders.decoder.decode(RollSnapshot.self, from: stored.bytes)
        #expect(snapshot.name == "成片卷")
        #expect(snapshot.frames.count == 1)
        let frame = snapshot.frames[0]
        #expect(frame.photoUUID != nil && server.objects[frame.photoUUID!] != nil)
        #expect(frame.renderedUUID != nil && server.objects[frame.renderedUUID!] != nil)
        // 簿记
        #expect(try rig.syncStore.allObjects().allSatisfy { $0.status == "uploaded" && $0.version == 1 })
    }

    @Test("幂等：内容未变再推零上传；改名后快照升版本、字节对象不重传")
    func pushIdempotentAndVersioned() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig, name: "卷A", status: "developed")
        let server = FakeSyncServer()
        _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                      server: server, accessToken: "t")
        let dump1 = server.uploads.map { "\($0.kind)@v\($0.version)#\(String($0.uuid.prefix(4)))" }
        #expect(server.uploads.count == 3, "push1 uploads: \(dump1)")
        // 第二次：全部跳过
        _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                      server: server, accessToken: "t")
        let dump2 = server.uploads.map { "\($0.kind)@v\($0.version)#\(String($0.uuid.prefix(4)))" }
        #expect(server.uploads.count == 3, "push2 uploads: \(dump2)")
        // 改卷名 → 快照哈希变 → 卷升 v2；原图/成片内容未变仍跳过
        var roll = try #require(try rig.rollStore.roll(rollID))
        roll.name = "卷A-改名"
        try rig.rollStore.updateRoll(roll)
        _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                      server: server, accessToken: "t")
        #expect(server.uploads.count == 4)
        let last = server.uploads.last!
        #expect(last.kind == "roll" && last.version == 2)
        #expect(try rig.syncStore.object(localKey: "roll:\(rollID)")?.version == 2)
    }

    @Test("服务端冲突拒绝：结果 false、簿记 failed、版本不前进")
    func pushRejected() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let server = FakeSyncServer()
        // 首次推送成功（uuid 落定、v1 在簿）
        let rollID = try makeRoll(rig, name: "被拒卷", status: "developed")
        _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                      server: server, accessToken: "t")
        let rollUUID = try #require(try rig.syncStore.object(localKey: "roll:\(rollID)")?.uuid)
        // 本地改名（同 uuid 新内容），服务端脚本化拒绝（对端版本更新）
        server.rejectUUIDs.insert(rollUUID)
        var roll = try #require(try rig.rollStore.roll(rollID))
        roll.name = "被拒卷-v2"
        try rig.rollStore.updateRoll(roll)
        let results = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                                server: server, accessToken: "t")
        #expect(results[rollUUID] == false)
        let record = try #require(try rig.syncStore.object(uuid: rollUUID))
        #expect(record.status == "failed")
        #expect(record.version == 1)  // 版本不前进
    }

    // MARK: - 删除

    @Test("删除已同步对象：服务端按当前版本 +1 落墓碑，本地映射移除")
    func deleteSynced() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig, name: "将删卷", status: "developed")
        let server = FakeSyncServer()
        _ = try await rig.engine.push(rollIDs: [rollID], normalPhotoIDs: [],
                                      server: server, accessToken: "t")
        let uuid = try #require(try rig.syncStore.object(localKey: "roll:\(rollID)")?.uuid)
        try await rig.engine.deleteSynced(uuid: uuid, server: server, accessToken: "t")
        #expect(server.deletes.count == 1)
        #expect(server.deletes.first?.uuid == uuid)
        #expect(server.deletes.first?.version == 1)  // 删除基于 v1（服务端落墓碑 v2）
        #expect(try rig.syncStore.object(uuid: uuid) == nil)
    }

    // MARK: - 换机恢复

    private func makeMeta(uuid: String, kind: String, version: Int = 1,
                          deleted: Bool = false, hash: String, bytes: Int) -> SyncObjectMeta {
        SyncObjectMeta(uuid: uuid, kind: kind, version: version, deviceOrigin: "oldPhone",
                       deleted: deleted, byteSize: bytes, contentHash: hash)
    }

    @Test("恢复计划：photo→rendered→roll 排序；墓碑与本地已知对象剔除")
    func restorePlanOrdering() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        // 本地已知对象
        try rig.syncStore.upsert(SyncObjectRecord(
            uuid: "known", kind: "photo", localKey: "film:x", version: 1, contentHash: "hk",
            byteSize: 1, pendingTombstone: false, status: "uploaded",
            deviceOrigin: "dev", syncedAt: nil))
        let manifest = [
            makeMeta(uuid: "r1", kind: "roll", hash: "hr", bytes: 10),
            makeMeta(uuid: "p1", kind: "photo", hash: "hp", bytes: 10),
            makeMeta(uuid: "d1", kind: "rendered", hash: "hd", bytes: 10),
            makeMeta(uuid: "t1", kind: "photo", deleted: true, hash: "ht", bytes: 10),
            makeMeta(uuid: "known", kind: "photo", hash: "hk", bytes: 1),
        ]
        let plan = try rig.engine.restorePlan(manifest: manifest)
        #expect(plan.map(\.uuid) == ["p1", "d1", "r1"])
    }

    @Test("应用恢复：卷/帧/照片/成片重建并可读；重导计划为空（幂等）")
    func applyRestore() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let server = FakeSyncServer()
        // 旧机内容：1 张照片 + 1 份成片 + 1 卷快照（帧引用前两者）
        let photoBytes = try TestImageFactory.makeHEIF(index: 21)
        let renderedBytes = try TestImageFactory.makeHEIF(index: 22)
        let photoMeta = makeMeta(uuid: "photo-1", kind: "photo",
                                 hash: PhotoStore.sha256Hex(photoBytes), bytes: photoBytes.count)
        let renderedMeta = makeMeta(uuid: "rendered-1", kind: "rendered",
                                    hash: PhotoStore.sha256Hex(renderedBytes), bytes: renderedBytes.count)
        server.seed(photoMeta, bytes: photoBytes)
        server.seed(renderedMeta, bytes: renderedBytes)
        let snapshot = RollSnapshot(
            name: "旧机卷", kind: "shot", filmID: nil, capacity: 36, shotCount: 1,
            status: "developed", startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sealedAt: Date(timeIntervalSince1970: 1_700_100_000),
            developedAt: Date(timeIntervalSince1970: 1_700_200_000),
            filmStock: "Kodak Portra 400", filmInfo: "2024 批次", format: "panoramic",
            camera: "Nikon FM2", shootStartedAt: Date(timeIntervalSince1970: 1_699_900_000),
            shootEndedAt: Date(timeIntervalSince1970: 1_699_950_000), lens: "50mm f/1.4",
            meteringISO: 400, shootLocation: "乌鲁木齐", devProcess: "C-41",
            devMachine: "SP3000", devLab: "测试店",
            labCompletedAt: Date(timeIntervalSince1970: 1_700_150_000), archiveNotes: "档案备注",
            halfMode: "full",
            frames: [RollSnapshot.FrameSnapshot(
                seq: 1, halfSlot: "A", photoUUID: "photo-1", renderedUUID: "rendered-1",
                note: "旧机备注", archiveNote: nil, renderStatus: "rendered", ev: 0.5)])
        let snapshotBytes = try CloudCoders.encoder.encode(snapshot)
        let rollMeta = makeMeta(uuid: "roll-1", kind: "roll",
                                hash: PhotoStore.sha256Hex(snapshotBytes), bytes: snapshotBytes.count)
        server.seed(rollMeta, bytes: snapshotBytes)

        let manifest = try await server.manifest(since: nil, accessToken: "t")
        let plan = try rig.engine.restorePlan(manifest: manifest)
        try await rig.engine.applyRestore(plan: plan, server: server, accessToken: "t")

        // 卷与帧重建
        let rolls = try rig.rollStore.listRolls()
        #expect(rolls.count == 1)
        #expect(rolls[0].name == "旧机卷")
        #expect(rolls[0].status == "developed")
        #expect(rolls[0].sealedAt == Date(timeIntervalSince1970: 1_700_100_000))
        #expect(rolls[0].filmStock == "Kodak Portra 400")
        #expect(rolls[0].filmInfo == "2024 批次")
        #expect(rolls[0].format == "panoramic")
        #expect(rolls[0].camera == "Nikon FM2")
        #expect(rolls[0].shootStartedAt == Date(timeIntervalSince1970: 1_699_900_000))
        #expect(rolls[0].shootEndedAt == Date(timeIntervalSince1970: 1_699_950_000))
        #expect(rolls[0].lens == "50mm f/1.4")
        #expect(rolls[0].meteringISO == 400)
        #expect(rolls[0].shootLocation == "乌鲁木齐")
        #expect(rolls[0].devProcess == "C-41")
        #expect(rolls[0].devMachine == "SP3000")
        #expect(rolls[0].devLab == "测试店")
        #expect(rolls[0].labCompletedAt == Date(timeIntervalSince1970: 1_700_150_000))
        #expect(rolls[0].archiveNotes == "档案备注")
        let frames = try rig.rollStore.frames(rollID: try #require(rolls[0].id))
        #expect(frames.count == 1)
        #expect(frames[0].note == "旧机备注")
        #expect(frames[0].noteStatus == "written")
        #expect(frames[0].renderStatus == "rendered")
        #expect(frames[0].ev == 0.5)
        // 照片与成片字节落库可读
        let photoID = try #require(frames[0].photoID)
        let photoRecord = try #require(try rig.photoStore.photo(id: photoID))
        #expect(try rig.photoStore.loadData(photoRecord) == photoBytes)
        let renderedName = try #require(frames[0].renderedPath)
        #expect(try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)) == renderedBytes)
        // 幂等：再导同一清单计划为空
        #expect(try rig.engine.restorePlan(manifest: manifest).isEmpty)
    }
}
