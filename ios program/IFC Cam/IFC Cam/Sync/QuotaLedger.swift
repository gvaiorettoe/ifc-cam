//
//  QuotaLedger.swift
//  IFC Cam
//
//  配额记账（契约 /quota 算法的客户端镜像；按内容去重、按差额记账）：
//  - usedBytes = 账号内全部存活（非墓碑）对象按 contentHash 去重后的 byteSize 合计；
//  - 上传对象的内容哈希已存在（任意存活对象引用）→ 记账增量 0；
//  - 删除对象仅当其 contentHash 再无存活引用时回收 byteSize（否则 0）。
//  纯函数，与 openapi.yaml /quota 描述逐句对应。
//

import Foundation

enum QuotaLedger {

    /// 当前占用：存活对象按内容哈希去重合计（同哈希取首次出现的 byteSize）。
    static func usedBytes(objects: [SyncObjectMeta]) -> Int {
        var seen: Set<String> = []
        var total = 0
        for object in objects where !object.deleted {
            if seen.insert(object.contentHash).inserted {
                total += object.byteSize
            }
        }
        return total
    }

    /// 上传一个对象引起的记账增量（内容已存活 → 0）。
    static func uploadDelta(objects: [SyncObjectMeta], newContentHash: String, newByteSize: Int) -> Int {
        let alive = objects.contains { !$0.deleted && $0.contentHash == newContentHash }
        return alive ? 0 : newByteSize
    }

    /// 删除一个对象引起的回收量（其内容仍有其他存活引用 → 0）。
    static func deleteReclaim(objects: [SyncObjectMeta], deletingUUID: String) -> Int {
        guard let target = objects.first(where: { $0.uuid == deletingUUID }), !target.deleted else { return 0 }
        let otherAliveRef = objects.contains {
            $0.uuid != deletingUUID && !$0.deleted && $0.contentHash == target.contentHash
        }
        return otherAliveRef ? 0 : target.byteSize
    }

    /// 计划推演：给定清单与一批「计划上传/删除」，返回操作后的占用（顺序敏感按入序应用）。
    static func projected(objects: [SyncObjectMeta],
                          uploads: [(contentHash: String, byteSize: Int)],
                          deletes: [String]) -> Int {
        var current = objects
        var used = usedBytes(objects: current)
        for upload in uploads {
            let delta = uploadDelta(objects: current, newContentHash: upload.contentHash, newByteSize: upload.byteSize)
            used += delta
            current.append(SyncObjectMeta(
                uuid: UUID().uuidString, kind: "photo", version: 1, deviceOrigin: "local",
                deleted: false, byteSize: upload.byteSize, contentHash: upload.contentHash))
        }
        for uuid in deletes {
            used -= deleteReclaim(objects: current, deletingUUID: uuid)
            current = current.map { $0.uuid == uuid ? SyncObjectMeta(
                uuid: $0.uuid, kind: $0.kind, version: $0.version + 1, deviceOrigin: $0.deviceOrigin,
                deleted: true, byteSize: $0.byteSize, contentHash: $0.contentHash) : $0 }
        }
        return used
    }
}
