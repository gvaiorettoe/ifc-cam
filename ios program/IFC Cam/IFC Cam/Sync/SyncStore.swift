//
//  SyncStore.swift
//  IFC Cam
//
//  同步簿记（计划 E）：每对象的服务端版本/内容哈希/状态落本地
//  （Documents/sync/sync.sqlite，GRDB 迁移纪律同 RollStore/PhotoStore）。
//  关注点分离：不动 rolls/photos 既有表。
//  sync_meta 键值存 deviceOrigin（设备来源 id）与清单游标。
//

import Foundation
import GRDB

/// 一个同步对象的本地簿记。
struct SyncObjectRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    /// 对象 UUID（首次选中同步时生成，稳定）。
    var uuid: String
    var kind: String                // roll | photo | rendered
    /// 本地键：roll → rolls.id；photo/rendered → "<storeTag>:<photoID|frameID>"。
    var localKey: String
    /// 已同步到服务端的版本（0 = 从未上传）。
    var version: Int
    /// 上次同步时的内容哈希（本地变更检测：变了才需要推新版本）。
    var contentHash: String
    var byteSize: Int
    /// 本地已删除待推墓碑。
    var pendingTombstone: Bool
    /// pending | uploaded | failed（保存状态可见：逐对象状态给界面）。
    var status: String
    var deviceOrigin: String
    var syncedAt: Date?

    static let databaseTableName = "sync_objects"

    enum CodingKeys: String, CodingKey {
        case uuid, kind, version, status
        case localKey = "local_key"
        case contentHash = "content_hash"
        case byteSize = "byte_size"
        case pendingTombstone = "pending_tombstone"
        case deviceOrigin = "device_origin"
        case syncedAt = "synced_at"
    }
}

nonisolated final class SyncStore: @unchecked Sendable {

    let directory: URL
    let dbPool: DatabasePool

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        dbPool = try DatabasePool(path: directory.appendingPathComponent("sync.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_sync") { db in
            try db.create(table: "sync_objects") { t in
                t.primaryKey("uuid", .text)
                t.column("kind", .text).notNull()
                t.column("local_key", .text).notNull()
                t.column("version", .integer).notNull().defaults(to: 0)
                t.column("content_hash", .text).notNull()
                t.column("byte_size", .integer).notNull().defaults(to: 0)
                t.column("pending_tombstone", .boolean).notNull().defaults(to: false)
                t.column("status", .text).notNull().defaults(to: "pending")
                t.column("device_origin", .text).notNull()
                t.column("synced_at", .datetime)
            }
            try db.create(table: "sync_meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
        }
        try migrator.migrate(dbPool)
    }

    // MARK: - 对象簿记

    func upsert(_ record: SyncObjectRecord) throws {
        try dbPool.write { db in try record.insert(db, onConflict: .replace) }
    }

    func object(uuid: String) throws -> SyncObjectRecord? {
        try dbPool.read { db in try SyncObjectRecord.fetchOne(db, key: uuid) }
    }

    func object(localKey: String) throws -> SyncObjectRecord? {
        try dbPool.read { db in
            try SyncObjectRecord.filter(Column("local_key") == localKey).fetchOne(db)
        }
    }

    func allObjects() throws -> [SyncObjectRecord] {
        try dbPool.read { db in try SyncObjectRecord.order(Column("uuid")).fetchAll(db) }
    }

    /// 保存状态可见：按状态分组的逐对象清单。
    func objects(status: String) throws -> [SyncObjectRecord] {
        try dbPool.read { db in
            try SyncObjectRecord.filter(Column("status") == status).order(Column("uuid")).fetchAll(db)
        }
    }

    func remove(uuid: String) throws {
        try dbPool.write { db in _ = try SyncObjectRecord.deleteOne(db, key: uuid) }
    }

    // MARK: - 元数据键值

    func meta(_ key: String) throws -> String? {
        try dbPool.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?", arguments: [key])
        }
    }

    func setMeta(_ key: String, value: String) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "INSERT INTO sync_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                arguments: [key, value])
        }
    }

    /// 设备来源 id：首次生成持久化（冲突字典序决胜的稳定输入）。
    func deviceOrigin() throws -> String {
        if let existing = try meta("deviceOrigin") { return existing }
        let fresh = UUID().uuidString
        try setMeta("deviceOrigin", value: fresh)
        return fresh
    }
}
