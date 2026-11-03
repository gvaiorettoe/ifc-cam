//
//  SyncEngine.swift
//  IFC Cam
//
//  手动单选同步引擎（计划 E；契约 server/openapi.yaml 逐字对齐）：
//  - 用户挑选卷/照片后才上传（无自动后台同步）；
//  - 决策 #30：拍摄中/冲扫中卷永不入选（输入侧过滤，引擎再挡一次）；
//  - 对象模型：roll = 卷快照 JSON（卷字段 + 帧清单 + 引用照片 uuid）；
//    photo = 原图字节；rendered = 成片字节；uuid 稳定（SyncStore 簿记映射）；
//  - 冲突纯函数：last-writer-wins (version, deviceOrigin 字典序决胜)，
//    同版本 tombstone 恒胜 update；
//  - 换机恢复：manifest → restorePlan → 应用写入新库（照片走 PhotoStore 纪律、
//    成片走 saveRendered、卷/帧重建并回映射）。
//  测试注入内存 SyncServing 假服务，不走真实网络。
//

import Foundation

/// 服务端接口（契约 /sync/* 镜像）。CloudClient 实现见 SyncClient.swift。
protocol SyncServing: Sendable {
    /// 增量清单（since 为已见最大版本；nil = 全量）。
    func manifest(since: Int?, accessToken: String) async throws -> [SyncObjectMeta]
    /// 上传（幂等 uuid+version）。返回 false = 被冲突规则拒绝。
    func upload(meta: SyncObjectMeta, rollMeta: Data?, bytes: Data, accessToken: String) async throws -> Bool
    /// 下载对象（字节 + 元数据；410 由实现抛 CloudClientError.gone）。
    func download(uuid: String, accessToken: String) async throws -> (meta: SyncObjectMeta, bytes: Data)
    /// 删除（生成 tombstone）。
    func delete(uuid: String, version: Int, accessToken: String) async throws
}

// MARK: - 冲突裁决（纯函数）

enum ConflictOutcome: Equatable, Sendable {
    /// 本地胜：推本地（更新或墓碑）。
    case pushLocal
    /// 远端胜：应用远端更新。
    case applyRemote
    /// 远端胜且为墓碑：本地内容下架。
    case applyRemoteTombstone
    /// 双方一致/无需动作。
    case noOp
}

enum ConflictResolver {
    /// 裁决本地与远端同一 uuid 的冲突：
    /// last-writer-wins by (version, deviceOrigin 字典序决胜)；同版本墓碑恒胜 update。
    static func resolve(
        local: (version: Int, origin: String, deleted: Bool),
        remote: (version: Int, origin: String, deleted: Bool)
    ) -> ConflictOutcome {
        if remote.version > local.version {
            return remote.deleted ? .applyRemoteTombstone : .applyRemote
        }
        if remote.version < local.version {
            return .pushLocal
        }
        // 同版本：墓碑恒胜
        if remote.deleted && !local.deleted { return .applyRemoteTombstone }
        if local.deleted && !remote.deleted { return .pushLocal }
        if local.deleted && remote.deleted { return .noOp }
        // 同版本同存活：设备来源字典序决胜（大者胜）
        if local.origin == remote.origin { return .noOp }
        return local.origin > remote.origin ? .pushLocal : .applyRemote
    }
}

// MARK: - 卷快照（roll 对象负载）

/// roll 对象的字节负载：卷字段 + 帧清单 + 引用对象 uuid。
struct RollSnapshot: Codable, Equatable, Sendable {
    struct FrameSnapshot: Codable, Equatable, Sendable {
        let seq: Int
        let halfSlot: String?
        let photoUUID: String?
        let renderedUUID: String?
        let note: String?
        let archiveNote: String?
        let renderStatus: String
        let ev: Double
    }

    let name: String
    let kind: String
    let filmID: String?
    let capacity: Int
    let shotCount: Int
    let status: String
    let startedAt: Date?
    let sealedAt: Date?
    let developedAt: Date?
    var filmStock: String? = nil
    var filmInfo: String? = nil
    var format: String? = nil
    var camera: String? = nil
    var shootStartedAt: Date? = nil
    var shootEndedAt: Date? = nil
    var lens: String? = nil
    var meteringISO: Int? = nil
    var shootLocation: String? = nil
    var devProcess: String? = nil
    var devMachine: String? = nil
    var devLab: String? = nil
    var labCompletedAt: Date? = nil
    var archiveNotes: String? = nil
    let halfMode: String
    let frames: [FrameSnapshot]
}

enum SyncEngineError: Error, Equatable {
    /// 决策 #30：未成片卷不可同步（界面入选层与本引擎双重拦截）。
    case undevelopedRoll(Int64)
    case rollNotFound(Int64)
    case photoMissing(String)
}

nonisolated final class SyncEngine: @unchecked Sendable {

    private let rollStore: RollStore
    /// 胶片模式原图库。
    private let photoStore: PhotoStore
    /// 普通模式照片库（可与胶片库同实例）。
    private let normalPhotoStore: PhotoStore
    private let syncStore: SyncStore

    init(rollStore: RollStore, photoStore: PhotoStore, normalPhotoStore: PhotoStore, syncStore: SyncStore) {
        self.rollStore = rollStore
        self.photoStore = photoStore
        self.normalPhotoStore = normalPhotoStore
        self.syncStore = syncStore
    }

    // MARK: - 选择与 uuid 映射

    /// 可同步的普通模式照片（普通照片无封卷概念，全部可选）。
    func selectableNormalPhotos() throws -> [PhotoRecord] {
        try normalPhotoStore.allPhotos()
    }

    /// 可同步的卷：已成片（含导入卷——status=developed）才可选（决策 #30）。
    func selectableRolls() throws -> [Roll] {
        try rollStore.listRolls().filter { $0.status == "developed" }
    }

    /// 本地键 → 稳定 uuid（首次生成落簿记）。
    private func uuid(forKind kind: String, localKey: String, contentHash: String, byteSize: Int) throws -> String {
        if let existing = try syncStore.object(localKey: localKey) {
            return existing.uuid
        }
        let fresh = UUID().uuidString
        try syncStore.upsert(SyncObjectRecord(
            uuid: fresh, kind: kind, localKey: localKey, version: 0,
            contentHash: contentHash, byteSize: byteSize, pendingTombstone: false,
            status: "pending", deviceOrigin: syncStore.deviceOrigin(), syncedAt: nil
        ))
        return fresh
    }

    private func contentHash(_ data: Data) -> String {
        PhotoStore.sha256Hex(data)
    }

    // MARK: - 推送（手动单选）

    /// 推送选中内容：roll 快照 + 其引用的原图/成片字节 + 单独选中的普通照片。
    /// 逐对象：内容哈希未变且已上传 → 跳过；变更 → version+1 上传。
    /// 返回各对象上传结果（uuid → accepted）。
    @discardableResult
    func push(rollIDs: [Int64], normalPhotoIDs: [String], server: SyncServing, accessToken: String) async throws -> [String: Bool] {
        var results: [String: Bool] = [:]
        for rollID in rollIDs {
            try await pushRoll(rollID, server: server, accessToken: accessToken, into: &results)
        }
        for photoID in normalPhotoIDs {
            try await pushNormalPhoto(photoID, server: server, accessToken: accessToken, into: &results)
        }
        return results
    }

    private func pushRoll(_ rollID: Int64, server: SyncServing, accessToken: String, into results: inout [String: Bool]) async throws {
        guard let roll = try rollStore.roll(rollID) else { throw SyncEngineError.rollNotFound(rollID) }
        // 决策 #30：未成片卷永不推
        guard roll.status == "developed" else { throw SyncEngineError.undevelopedRoll(rollID) }
        let frames = try rollStore.frames(rollID: rollID)
        let origin = try syncStore.deviceOrigin()

        // 先推引用的字节对象（原图/成片），uuid 落定后写进快照
        var snapshots: [RollSnapshot.FrameSnapshot] = []
        for frame in frames {
            var photoUUID: String?
            var renderedUUID: String?
            if let photoID = frame.photoID,
               let record = try photoStore.photo(id: photoID) {
                let data = try photoStore.loadData(record)
                photoUUID = try await pushBytes(
                    data, kind: "photo", localKey: "film:\(photoID)",
                    server: server, accessToken: accessToken, into: &results)
            }
            if let renderedName = frame.renderedPath {
                let data = try Data(contentsOf: rollStore.renderedDirectory.appendingPathComponent(renderedName))
                renderedUUID = try await pushBytes(
                    data, kind: "rendered", localKey: "rendered:\(renderedName)",
                    server: server, accessToken: accessToken, into: &results)
            }
            snapshots.append(RollSnapshot.FrameSnapshot(
                seq: frame.seq, halfSlot: frame.halfSlot,
                photoUUID: photoUUID, renderedUUID: renderedUUID,
                note: frame.note, archiveNote: frame.archiveNote,
                renderStatus: frame.renderStatus, ev: frame.ev
            ))
        }

        let snapshot = RollSnapshot(
            name: roll.name, kind: roll.kind, filmID: roll.filmID,
            capacity: roll.capacity, shotCount: roll.shotCount, status: roll.status,
            startedAt: roll.startedAt, sealedAt: roll.sealedAt, developedAt: roll.developedAt,
            filmStock: roll.filmStock, filmInfo: roll.filmInfo, format: roll.format,
            camera: roll.camera, shootStartedAt: roll.shootStartedAt,
            shootEndedAt: roll.shootEndedAt, lens: roll.lens, meteringISO: roll.meteringISO,
            shootLocation: roll.shootLocation, devProcess: roll.devProcess,
            devMachine: roll.devMachine, devLab: roll.devLab,
            labCompletedAt: roll.labCompletedAt, archiveNotes: roll.archiveNotes,
            halfMode: roll.halfMode, frames: snapshots
        )
        let bytes = try CloudCoders.encoder.encode(snapshot)
        let hash = contentHash(bytes)
        let uuid = try uuid(forKind: "roll", localKey: "roll:\(rollID)", contentHash: hash, byteSize: bytes.count)
        try await uploadOne(
            uuid: uuid, kind: "roll", localKey: "roll:\(rollID)",
            bytes: bytes, rollMeta: bytes, hash: hash, origin: origin,
            server: server, accessToken: accessToken, into: &results)
    }

    private func pushNormalPhoto(_ photoID: String, server: SyncServing, accessToken: String, into results: inout [String: Bool]) async throws {
        guard let record = try normalPhotoStore.photo(id: photoID), record.deletedAt == nil else {
            throw SyncEngineError.photoMissing(photoID)
        }
        let data = try normalPhotoStore.loadData(record)
        _ = try await pushBytes(
            data, kind: "photo", localKey: "normal:\(photoID)",
            server: server, accessToken: accessToken, into: &results)
    }

    /// 字节对象推送：哈希未变且已上传 → 跳过（沿用上次结果 true）；否则版本+1 上传。
    /// 返回对象 uuid。
    private func pushBytes(_ data: Data, kind: String, localKey: String,
                           server: SyncServing, accessToken: String,
                           into results: inout [String: Bool]) async throws -> String {
        let hash = contentHash(data)
        let uuid = try uuid(forKind: kind, localKey: localKey, contentHash: hash, byteSize: data.count)
        try await uploadOne(
            uuid: uuid, kind: kind, localKey: localKey,
            bytes: data, rollMeta: nil, hash: hash, origin: syncStore.deviceOrigin(),
            server: server, accessToken: accessToken, into: &results)
        return uuid
    }

    private func uploadOne(uuid: String, kind: String, localKey: String,
                           bytes: Data, rollMeta: Data?, hash: String, origin: String,
                           server: SyncServing, accessToken: String,
                           into results: inout [String: Bool]) async throws {
        let existing = try syncStore.object(uuid: uuid)
        if let existing, existing.status == "uploaded", existing.contentHash == hash, !existing.pendingTombstone {
            results[uuid] = true  // 幂等跳过：内容未变
            return
        }
        let version = (existing?.version ?? 0) + 1
        let meta = SyncObjectMeta(
            uuid: uuid, kind: kind, version: version, deviceOrigin: origin,
            deleted: false, byteSize: bytes.count, contentHash: hash
        )
        do {
            let accepted = try await server.upload(meta: meta, rollMeta: rollMeta, bytes: bytes, accessToken: accessToken)
            try syncStore.upsert(SyncObjectRecord(
                uuid: uuid, kind: kind, localKey: localKey,
                version: accepted ? version : (existing?.version ?? 0),
                contentHash: hash, byteSize: bytes.count, pendingTombstone: false,
                status: accepted ? "uploaded" : "failed",
                deviceOrigin: origin, syncedAt: accepted ? .now : nil
            ))
            results[uuid] = accepted
        } catch {
            try syncStore.upsert(SyncObjectRecord(
                uuid: uuid, kind: kind, localKey: localKey,
                version: existing?.version ?? 0,
                contentHash: hash, byteSize: bytes.count, pendingTombstone: false,
                status: "failed", deviceOrigin: origin, syncedAt: nil
            ))
            throw error
        }
    }

    // MARK: - 删除（墓碑）

    /// 删除已同步对象：发送删除基于的当前版本（服务端落墓碑版本 = 该版本 +1，契约语义）；
    /// 本地簿记移除映射。
    func deleteSynced(uuid: String, server: SyncServing, accessToken: String) async throws {
        guard let record = try syncStore.object(uuid: uuid) else { return }
        try await server.delete(uuid: uuid, version: record.version, accessToken: accessToken)
        try syncStore.remove(uuid: uuid)
    }

    // MARK: - 换机恢复（拉取）

    /// 恢复计划：清单中存活（非墓碑）且本地未映射的对象；卷在其引用照片之后应用。
    func restorePlan(manifest: [SyncObjectMeta]) throws -> [SyncObjectMeta] {
        let alive = manifest.filter { !$0.deleted }
        let known = try syncStore.allObjects().map(\.uuid)
        let fresh = alive.filter { !known.contains($0.uuid) }
        // 顺序：photo → rendered → roll（roll 引用前两者）
        let rank = ["photo": 0, "rendered": 1, "roll": 2]
        return fresh.sorted { (rank[$0.kind] ?? 9) < (rank[$1.kind] ?? 9) }
    }

    /// 应用恢复计划：下载字节并写入新库（照片新 UUID、成片新文件、卷/帧重建）。
    /// 幂等：计划外的已存在对象由 restorePlan 过滤；重复应用同一计划因映射已建而天然跳过。
    func applyRestore(plan: [SyncObjectMeta], server: SyncServing, accessToken: String) async throws {
        var photoIDByUUID: [String: String] = [:]   // 远端 uuid → 本地 photoID
        var renderedNameByUUID: [String: String] = [:]
        for meta in plan {
            switch meta.kind {
            case "photo":
                let (_, bytes) = try await server.download(uuid: meta.uuid, accessToken: accessToken)
                let record = try photoStore.savePhoto(data: bytes)
                photoIDByUUID[meta.uuid] = record.id
                try syncStore.upsert(SyncObjectRecord(
                    uuid: meta.uuid, kind: meta.kind, localKey: "restored:\(record.id)",
                    version: meta.version, contentHash: meta.contentHash, byteSize: meta.byteSize,
                    pendingTombstone: false, status: "uploaded",
                    deviceOrigin: meta.deviceOrigin, syncedAt: .now))
            case "rendered":
                let (_, bytes) = try await server.download(uuid: meta.uuid, accessToken: accessToken)
                let name = try rollStore.saveRendered(bytes)
                renderedNameByUUID[meta.uuid] = name
                try syncStore.upsert(SyncObjectRecord(
                    uuid: meta.uuid, kind: meta.kind, localKey: "restored:\(name)",
                    version: meta.version, contentHash: meta.contentHash, byteSize: meta.byteSize,
                    pendingTombstone: false, status: "uploaded",
                    deviceOrigin: meta.deviceOrigin, syncedAt: .now))
            case "roll":
                let (_, bytes) = try await server.download(uuid: meta.uuid, accessToken: accessToken)
                let snapshot = try CloudCoders.decoder.decode(RollSnapshot.self, from: bytes)
                let rollID = try rollStore.insertRoll(Roll(
                    name: snapshot.name, filmID: snapshot.filmID, capacity: snapshot.capacity,
                    shotCount: snapshot.shotCount, status: snapshot.status,
                    kind: snapshot.kind, halfMode: snapshot.halfMode,
                    startedAt: snapshot.startedAt
                ))
                if var restored = try rollStore.roll(rollID) {
                    restored.sealedAt = snapshot.sealedAt
                    restored.developedAt = snapshot.developedAt
                    restored.filmStock = snapshot.filmStock
                    restored.filmInfo = snapshot.filmInfo
                    restored.format = snapshot.format
                    restored.camera = snapshot.camera
                    restored.shootStartedAt = snapshot.shootStartedAt
                    restored.shootEndedAt = snapshot.shootEndedAt
                    restored.lens = snapshot.lens
                    restored.meteringISO = snapshot.meteringISO
                    restored.shootLocation = snapshot.shootLocation
                    restored.devProcess = snapshot.devProcess
                    restored.devMachine = snapshot.devMachine
                    restored.devLab = snapshot.devLab
                    restored.labCompletedAt = snapshot.labCompletedAt
                    restored.archiveNotes = snapshot.archiveNotes
                    try rollStore.updateRoll(restored)
                }
                for frame in snapshot.frames {
                    var newFrame = Frame(
                        rollID: rollID, seq: frame.seq,
                        photoID: frame.photoUUID.flatMap { photoIDByUUID[$0] },
                        halfType: snapshot.halfMode, halfSlot: frame.halfSlot ?? "A",
                        ev: frame.ev
                    )
                    newFrame.note = frame.note
                    newFrame.noteStatus = frame.note == nil ? "blank" : "written"
                    newFrame.archiveNote = frame.archiveNote
                    newFrame.renderStatus = frame.renderStatus
                    newFrame.renderedPath = frame.renderedUUID.flatMap { renderedNameByUUID[$0] }
                    try rollStore.insertFrame(newFrame)
                }
                try syncStore.upsert(SyncObjectRecord(
                    uuid: meta.uuid, kind: meta.kind, localKey: "restored-roll:\(rollID)",
                    version: meta.version, contentHash: meta.contentHash, byteSize: meta.byteSize,
                    pendingTombstone: false, status: "uploaded",
                    deviceOrigin: meta.deviceOrigin, syncedAt: .now))
            default:
                continue
            }
        }
    }
}
