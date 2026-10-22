//
//  MemoryStore.swift
//  IFC Cam
//
//  回忆持久化（回忆六件套 ②③，Immich memory.service.ts 状态位模式）：
//  - 生成的候选（按日/那年今日）物化为记录：seenAt（首次浮现）与 isSaved（用户收藏）
//    状态位持久化；refresh 只更新候选成员，绝不重置用户状态；
//  - 手动回忆 CRUD：新建（选照片）、改名、删除、增删成员照片；
//  - 成员以照片 id 存储，读取时按现存照片剪枝（照片被清理不留空壳引用）；
//  - 表建在照片库同一 sqlite（v8_memories 迁移），与 MemoryEntryStore 记录并存。
//
//  nonisolated：GRDB DatabasePool 自身线程安全（与 TripStore 同纪律）。
//

import Foundation
import GRDB

/// 一条持久化回忆。
struct MemoryRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable, Identifiable {
    /// "day:YYYY-MM-DD" / "otd:YYYY-MM-DD" / "manual:<uuid>"。
    var id: String
    var kind: String              // day | onThisDay | manual
    var title: String
    /// 锚日（当地日历日起点）；manual 为创建日。
    var day: Date
    /// 成员照片 id（JSON 数组）。
    var photoIDs: [String]
    var createdAt: Date
    /// 首次浮现时间（只在第一次写，之后刷新不改）。
    var seenAt: Date?
    /// 用户收藏（心/书签）。
    var isSaved: Bool

    static let databaseTableName = "memories"

    enum CodingKeys: String, CodingKey {
        case id, kind, title, day
        case photoIDsJSON = "photo_ids_json"
        case createdAt = "created_at"
        case seenAt = "seen_at"
        case isSaved = "is_saved"
    }

    init(id: String, kind: String, title: String, day: Date, photoIDs: [String],
         createdAt: Date = .now, seenAt: Date? = nil, isSaved: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.day = day
        self.photoIDs = photoIDs
        self.createdAt = createdAt
        self.seenAt = seenAt
        self.isSaved = isSaved
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        day = try container.decode(Date.self, forKey: .day)
        let json = try container.decode(String.self, forKey: .photoIDsJSON)
        photoIDs = (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        seenAt = try container.decodeIfPresent(Date.self, forKey: .seenAt)
        isSaved = try container.decode(Bool.self, forKey: .isSaved)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(day, forKey: .day)
        let data = (try? JSONEncoder().encode(photoIDs)) ?? Data("[]".utf8)
        try container.encode(String(data: data, encoding: .utf8) ?? "[]", forKey: .photoIDsJSON)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(seenAt, forKey: .seenAt)
        try container.encode(isSaved, forKey: .isSaved)
    }
}

enum MemoryStoreError: Error, Equatable {
    case notFound
    case notManual
    case emptyPhotos
}

nonisolated final class MemoryStore: @unchecked Sendable {

    private let dbPool: DatabasePool

    init(photoStore: PhotoStore) throws {
        self.dbPool = photoStore.dbPool
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v8_memories") { db in
            try db.create(table: "memories") { t in
                t.primaryKey("id", .text)
                t.column("kind", .text).notNull()
                t.column("title", .text).notNull().defaults(to: "")
                t.column("day", .datetime).notNull()
                t.column("photo_ids_json", .text).notNull().defaults(to: "[]")
                t.column("created_at", .datetime).notNull()
                t.column("seen_at", .datetime)
                t.column("is_saved", .boolean).notNull().defaults(to: false)
            }
        }
        try migrator.migrate(dbPool)
    }

    // MARK: - 候选物化（refresh 只更新候选，不动用户状态位）

    /// 把生成候选物化为记录：新候选插入（seenAt 留空待首次浮现）；既有候选只更新
    /// 成员与锚日；消失的候选（如成员清空）删除记录但保留手动回忆与被收藏项。
    /// 返回物化后的全部生成类记录 id 清单（测试断言用）。
    @discardableResult
    func refreshCandidates(_ candidates: [MemoryCandidate], titles: (String) -> String) throws -> [String] {
        try dbPool.write { db in
            let existing = try MemoryRecord.fetchAll(db)
            let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
            var kept: [String] = []
            for candidate in candidates {
                kept.append(candidate.id)
                if var record = existingByID[candidate.id] {
                    // 只更新候选内容；seenAt/isSaved/createdAt 用户状态原样保留
                    record.photoIDs = candidate.photoIDs
                    record.day = candidate.day
                    try record.update(db)
                } else {
                    try MemoryRecord(
                        id: candidate.id, kind: candidate.kind.rawValue,
                        title: titles(candidate.id), day: candidate.day,
                        photoIDs: candidate.photoIDs
                    ).insert(db)
                }
            }
            // 消失的生成类候选删除（手动回忆与被收藏的不动——用户状态不随重算丢）
            for record in existing where record.kind != "manual" && !record.isSaved {
                if !kept.contains(record.id) {
                    _ = try record.delete(db)
                }
            }
            return kept
        }
    }

    // MARK: - 查询

    func all() throws -> [MemoryRecord] {
        try dbPool.read { db in try MemoryRecord.fetchAll(db) }
    }

    func record(_ id: String) throws -> MemoryRecord? {
        try dbPool.read { db in try MemoryRecord.fetchOne(db, key: id) }
    }

    /// 列表口径：按现存照片剪枝后仍有成员的记录；分区内锚日倒序。
    func visibleRecords(existingPhotoIDs: Set<String>) throws -> [MemoryRecord] {
        try all().compactMap { record in
            let pruned = record.photoIDs.filter { existingPhotoIDs.contains($0) }
            guard !pruned.isEmpty else { return nil }
            var copy = record
            copy.photoIDs = pruned
            return copy
        }
    }

    // MARK: - 状态位

    /// 首次浮现：只在 seenAt 为空时写一次（重复浮现不刷新时间）。
    func markSeen(id: String) throws {
        try dbPool.write { db in
            guard var record = try MemoryRecord.fetchOne(db, key: id),
                  record.seenAt == nil else { return }
            record.seenAt = .now
            try record.update(db)
        }
    }

    func setSaved(id: String, _ saved: Bool) throws {
        try dbPool.write { db in
            guard var record = try MemoryRecord.fetchOne(db, key: id) else { return }
            record.isSaved = saved
            try record.update(db)
        }
    }

    // MARK: - 手动回忆 CRUD（②）

    @discardableResult
    func createManual(title: String, photoIDs: [String]) throws -> MemoryRecord {
        guard !photoIDs.isEmpty else { throw MemoryStoreError.emptyPhotos }
        let record = MemoryRecord(
            id: "manual:\(UUID().uuidString)", kind: "manual",
            title: title, day: .now, photoIDs: photoIDs, seenAt: .now
        )
        try dbPool.write { db in try record.insert(db) }
        return record
    }

    func rename(id: String, title: String) throws {
        try dbPool.write { db in
            guard var record = try MemoryRecord.fetchOne(db, key: id) else {
                throw MemoryStoreError.notFound
            }
            guard record.kind == "manual" else { throw MemoryStoreError.notManual }
            record.title = title
            try record.update(db)
        }
    }

    func delete(id: String) throws {
        try dbPool.write { db in
            guard let record = try MemoryRecord.fetchOne(db, key: id) else { return }
            guard record.kind == "manual" else { throw MemoryStoreError.notManual }
            _ = try record.delete(db)
        }
    }

    func addPhotos(id: String, _ ids: [String]) throws {
        try dbPool.write { db in
            guard var record = try MemoryRecord.fetchOne(db, key: id) else {
                throw MemoryStoreError.notFound
            }
            guard record.kind == "manual" else { throw MemoryStoreError.notManual }
            let merged = record.photoIDs + ids.filter { !record.photoIDs.contains($0) }
            record.photoIDs = merged
            try record.update(db)
        }
    }

    func removePhotos(id: String, _ ids: [String]) throws {
        try dbPool.write { db in
            guard var record = try MemoryRecord.fetchOne(db, key: id) else {
                throw MemoryStoreError.notFound
            }
            guard record.kind == "manual" else { throw MemoryStoreError.notManual }
            let remaining = record.photoIDs.filter { !ids.contains($0) }
            guard !remaining.isEmpty else { throw MemoryStoreError.emptyPhotos }
            record.photoIDs = remaining
            try record.update(db)
        }
    }
}
