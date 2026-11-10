//
//  PhotoStore.swift
//  IFC Cam
//
//  计划 F1：拍摄可靠保存（原子写入 + DB 事务）。
//

import CryptoKit
import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers

/// 一条记录对应一张已提交的照片文件。
struct PhotoRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    var id: String
    var fileName: String
    var createdAt: Date
    /// 拍摄时间（W6 四类时间戳之一）：本机拍摄 = 落库时刻；导入 = EXIF 原拍摄时间；
    /// nil = 未知日期（不用当前日期冒充，D5）。
    var takenAt: Date?
    var byteSize: Int
    var sha256: String
    var orientation: Int32
    var width: Int32
    var height: Int32
    /// 渲染期 EV 补偿（计划 F3）：拍摄期硬件承载时落盘 0；仅软件回落/后期重调时非零。
    var renderEVBias: Float
    /// 普通模式的非破坏性胶片选择；nil 表示无滤镜。胶片卷原片保持 nil。
    var filmSimID: String?
    /// 实况配对视频文件名（<id>.mov，与照片同目录）；nil = 静态照片（决策 #2）。
    var liveVideoName: String?
    /// 拍摄位置（决策 #22 足迹）；nil = 未开启/未授权/定位失败。导出系统相册不带（决策 #21）。
    var latitude: Double?
    var longitude: Double?
    /// 地点名反解析缓存（决策 #22：缓存，不频繁反解析）。
    var locationName: String?
    /// 半格「记录一下」旁注（§3.1）；nil/空串 = 未写。只存文字，语音不落盘（决策 #31）。
    var note: String?
    /// 半格同格分组 ID：同格两张照片共享同一 UUID；nil = 135 画幅单张。
    var halfframeGroupID: String?
    /// 收藏标记（图库多选/详情页 ♥，对齐 Web album is_favorite）。
    var isFavorite: Bool = false
    /// 用户删除后保留 30 天；原图和实况文件仍在本地，可恢复。
    var deletedAt: Date? = nil

    static let databaseTableName = "photos"

    /// DB 列名对齐计划 B 的 SQLite schema（snake_case），Swift 侧保持 camelCase。
    enum CodingKeys: String, CodingKey {
        case id, fileName, createdAt, byteSize, sha256, orientation, width, height
        case takenAt = "taken_at"
        case renderEVBias = "render_ev_bias"
        case filmSimID = "film_sim_id"
        case liveVideoName = "live_video_name"
        case latitude, longitude
        case locationName = "location_name"
        case note
        case halfframeGroupID = "halfframe_group_id"
        case isFavorite = "is_favorite"
        case deletedAt = "deleted_at"
    }
}

struct MemoryEntry: Codable, FetchableRecord, Identifiable, PersistableRecord, Sendable {
    var id: Int64?
    var photoID: String
    var memoryID: String?
    var createdAt: Date
    var text: String
    var stickers: [String]

    static let databaseTableName = "photo_memory_entries"

    enum CodingKeys: String, CodingKey {
        case id
        case photoID = "photo_id"
        case memoryID = "memory_id"
        case createdAt = "created_at"
        case text
        case stickersJSON = "stickers_json"
    }

    init(
        id: Int64? = nil,
        photoID: String,
        memoryID: String? = nil,
        createdAt: Date,
        text: String,
        stickers: [String]
    ) {
        self.id = id
        self.photoID = photoID
        self.memoryID = memoryID
        self.createdAt = createdAt
        self.text = text
        self.stickers = stickers
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int64.self, forKey: .id)
        photoID = try container.decode(String.self, forKey: .photoID)
        memoryID = try container.decodeIfPresent(String.self, forKey: .memoryID)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        text = try container.decode(String.self, forKey: .text)
        let json = try container.decode(String.self, forKey: .stickersJSON)
        stickers = try JSONDecoder().decode([String].self, from: Data(json.utf8))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(photoID, forKey: .photoID)
        try container.encodeIfPresent(memoryID, forKey: .memoryID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(text, forKey: .text)
        let data = try JSONEncoder().encode(stickers)
        try container.encode(String(data: data, encoding: .utf8) ?? "[]", forKey: .stickersJSON)
    }
}

enum MemoryEntryError: Error, Equatable {
    case empty
    case tooManyStickers
    case stickerTooLong
}

/// 保存序列的阶段划分，崩溃注入点按此定位。
enum SavePhase: Sendable {
    /// tmp 文件写入 + F_FULLFSYNC 之后
    case tmpWritten
    /// 原子 rename 为正式名 + 目录 fsync 之后
    case renamed
    /// DB 事务提交之后
    case committed
}

/// 测试注入的「强杀」错误。
struct InjectedCrash: Error, Sendable {
    let phase: SavePhase
}

/// 启动恢复报告。
struct RecoveryReport: Sendable, Equatable {
    var removedTmpFiles = 0
    var orphanFiles = 0
    var orphanRecords = 0
}

/// 文件与记录的一致性对账报告。
struct ConsistencyReport: Sendable, Equatable {
    var recordCount = 0
    var fileCount = 0
    var tmpCount = 0
    var recordsMissingFile: [String] = []
    var filesMissingRecord: [String] = []
    var corruptFiles: [String] = []
    /// 记录声明了实况视频但 .mov 已丢失的照片 id（原图仍可恢复）。
    var liveVideosMissing: [String] = []
}

/// 拍摄可靠保存（计划 F1 铁律）：
///
/// 写盘顺序 = Data → tmp 文件 → F_FULLFSYNC → rename 正式名 → 目录 fsync → DB 事务提交。
/// 任一步失败整体回滚（DB 提交失败时删除已落盘文件）。
/// 启动时调用 recover()：清 tmp 残留、删「有文件无记录」的孤儿文件、删「有记录无文件」的孤儿记录。
/// nonisolated：数据库与文件操作由 GRDB/文件系统自身保证线程安全，不占主 Actor
/// （默认 MainActor 隔离会把 deinit 推迟到主线程，重启恢复路径会撞到未释放的 SQLite 句柄）。
nonisolated final class PhotoStore: @unchecked Sendable {

    enum StoreError: Error {
        case photoNotFound
    }

    let directory: URL
    let dbPool: DatabasePool
    private let fm = FileManager.default

    /// 测试/调试钩子：在阶段之间同步回调，抛错即中断保存序列（模拟 kill -9）。
    var phaseHook: ((SavePhase) throws -> Void)?

    init(directory: URL) throws {
        self.directory = directory
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        dbPool = try DatabasePool(path: directory.appendingPathComponent("photos.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_photos") { db in
            try db.create(table: "photos") { t in
                t.primaryKey("id", .text)
                t.column("fileName", .text).notNull().unique()
                t.column("createdAt", .datetime).notNull()
                t.column("byteSize", .integer).notNull()
                t.column("sha256", .text).notNull()
                t.column("orientation", .integer).notNull()
                t.column("width", .integer).notNull()
                t.column("height", .integer).notNull()
            }
        }
        // 计划 F3：render_ev_bias（拍摄期硬件承载 ⇒ 落盘 0，管线不二次补偿）。
        // 旧记录全部默认 0——F1 阶段尚无软件补偿路径，符合硬件承载口径。
        migrator.registerMigration("v2_render_ev_bias") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "render_ev_bias", .double).notNull().defaults(to: 0.0)
            }
        }
        migrator.registerMigration("v3_film_sim_id") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "film_sim_id", .text)
            }
        }
        // 实况配对视频（决策 #2）：<id>.mov 与照片同目录，记录只存文件名。
        migrator.registerMigration("v4_live_video_name") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "live_video_name", .text)
            }
        }
        // 拍摄位置（决策 #22 足迹）与地点名缓存。
        migrator.registerMigration("v5_location") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "latitude", .double)
                t.add(column: "longitude", .double)
                t.add(column: "location_name", .text)
            }
        }
        migrator.registerMigration("v6_memory_entries") { db in
            try db.create(table: "photo_memory_entries") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("photo_id", .text).notNull().references("photos", onDelete: .cascade)
                t.column("memory_id", .text)
                t.column("created_at", .datetime).notNull()
                t.column("text", .text).notNull().defaults(to: "")
                t.column("stickers_json", .text).notNull().defaults(to: "[]")
            }
            try db.create(index: "idx_photo_memory_entries_photo", on: "photo_memory_entries", columns: ["photo_id", "id"])
        }
        // W6：拍摄时间独立于落库时间（导入件 EXIF 原时间；nil = 未知日期，不以当前冒充）。
        // 既有行回填 taken_at = createdAt——存量均为本机拍摄，拍摄即落库，语义等价。
        migrator.registerMigration("v7_taken_at") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "taken_at", .datetime)
            }
            try db.execute(sql: "UPDATE photos SET taken_at = createdAt WHERE taken_at IS NULL")
        }
        // §3.1 半格·随拍随记：旁注文字与同格分组 ID（同格两张共享同一 UUID）。
        migrator.registerMigration("v8_halfframe_note") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "note", .text)
                t.add(column: "halfframe_group_id", .text)
            }
            try db.create(index: "idx_photos_halfframe_group", on: "photos", columns: ["halfframe_group_id"])
        }
        // 收藏标记（图库 ♥，对齐 Web album is_favorite；存量默认未收藏）。
        migrator.registerMigration("v9_is_favorite") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "is_favorite", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("v10_recently_deleted") { db in
            try db.alter(table: "photos") { t in
                t.add(column: "deleted_at", .datetime)
            }
            try db.create(index: "idx_photos_deleted_at", on: "photos", columns: ["deleted_at"])
        }
        try migrator.migrate(dbPool)
    }

    // MARK: - 保存

    @discardableResult
    func savePhoto(data: Data, orientation: Int32 = 1, width: Int32 = 0, height: Int32 = 0,
                   renderEVBias: Float = 0, filmSimID: String? = nil,
                   liveVideoData: Data? = nil, location: LocationFix? = nil,
                   takenAt: Date? = nil, halfframeGroupID: String? = nil) throws -> PhotoRecord {
        let id = UUID().uuidString
        // 决策 #22：有定位时把 GPS 写入 EXIF（像素直拷不改；合并失败退回原数据，不阻断保存）。
        let photoData: Data
        if let location,
           let merged = try? PhotoGeotag.embedding(PhotoGeotag.gpsMetadata(for: location), in: data) {
            photoData = merged
        } else {
            photoData = data
        }
        let fileName = "\(id).\(Self.fileExtension(for: photoData))"
        let tmpURL = directory.appendingPathComponent("tmp_\(id)")
        let finalURL = directory.appendingPathComponent(fileName)

        // 实况配对视频先行落盘（同一纪律：tmp → F_FULLFSYNC → rename → 目录 fsync）。
        // 照片或 DB 任一步失败，两个文件一起回滚，不留孤儿。
        var liveVideoName: String?
        if let liveVideoData {
            let videoName = "\(id).mov"
            let tmpVideoURL = directory.appendingPathComponent("tmp_\(id).mov")
            let finalVideoURL = directory.appendingPathComponent(videoName)
            try Self.writeWithFullSync(liveVideoData, to: tmpVideoURL)
            try fm.moveItem(at: tmpVideoURL, to: finalVideoURL)
            try Self.fullSync(directory: directory)
            liveVideoName = videoName
        }

        let record: PhotoRecord
        do {
            record = try savePhotoFileAndCommit(
                id: id, fileName: fileName, tmpURL: tmpURL, finalURL: finalURL,
                data: photoData, orientation: orientation, width: width, height: height,
                renderEVBias: renderEVBias, filmSimID: filmSimID, liveVideoName: liveVideoName,
                location: location, takenAt: takenAt, halfframeGroupID: halfframeGroupID
            )
        } catch {
            // 照片写入/改名/DB 提交任一步失败：配对视频一并回滚
            if let liveVideoName {
                try? fm.removeItem(at: directory.appendingPathComponent(liveVideoName))
                try? Self.fullSync(directory: directory)
            }
            throw error
        }
        return record
    }

    /// savePhoto 的照片文件落盘 + DB 提交段（原 F1 三阶段纪律）；
    /// 拆出供实况路径统一 catch 回滚配对视频。
    private func savePhotoFileAndCommit(
        id: String, fileName: String, tmpURL: URL, finalURL: URL,
        data: Data, orientation: Int32, width: Int32, height: Int32,
        renderEVBias: Float, filmSimID: String?, liveVideoName: String?,
        location: LocationFix?, takenAt: Date?, halfframeGroupID: String?
    ) throws -> PhotoRecord {
        // 1) 写 tmp + F_FULLFSYNC（APFS 掉电屏障）
        try Self.writeWithFullSync(data, to: tmpURL)
        try phaseHook?(.tmpWritten)

        // 2) 同卷原子 rename + 目录 fsync（持久化目录项）
        try fm.moveItem(at: tmpURL, to: finalURL)
        try Self.fullSync(directory: directory)
        try phaseHook?(.renamed)

        // 3) DB 事务提交；失败则删除已落盘文件，整体回滚
        let record = PhotoRecord(
            id: id,
            fileName: fileName,
            createdAt: Date(),
            takenAt: takenAt,
            byteSize: data.count,
            sha256: Self.sha256Hex(data),
            orientation: orientation,
            width: width,
            height: height,
            renderEVBias: renderEVBias,
            filmSimID: filmSimID,
            liveVideoName: liveVideoName,
            latitude: location?.latitude,
            longitude: location?.longitude,
            locationName: nil,
            note: nil,
            halfframeGroupID: halfframeGroupID,
            isFavorite: false
        )
        do {
            try dbPool.write { db in try record.insert(db) }
        } catch {
            try? fm.removeItem(at: finalURL)
            try? Self.fullSync(directory: directory)
            throw error
        }
        try phaseHook?(.committed)
        return record
    }

    // MARK: - 启动恢复

    @discardableResult
    func recover() throws -> RecoveryReport {
        var report = RecoveryReport()
        let listed = try fm.contentsOfDirectory(atPath: directory.path)

        // tmp_* 残留：写入中途被杀，一律清除
        for name in listed where name.hasPrefix("tmp_") {
            try fm.removeItem(atPath: directory.appendingPathComponent(name).path)
            report.removedTmpFiles += 1
        }
        // 后续对账只看正式文件。实况配对视频的 tmp 名是 tmp_<id>.mov：若仍留在列表里，
        // 会被下方「孤儿 .mov」再删一次，removeItem 抛「文件不存在」使整个恢复失败，
        // 普通模式相册因此整次启动不可用（2026-11-10 审查用临时测试复现）。
        let names = listed.filter { !$0.hasPrefix("tmp_") }

        let records = try dbPool.read { db in try PhotoRecord.fetchAll(db) }
        let recorded = Set(records.map(\.fileName))
        let onDisk = Set(names.filter(Self.isPhotoFile))

        // 有文件无记录：rename 后未提交，删除
        for name in onDisk.subtracting(recorded) {
            try fm.removeItem(atPath: directory.appendingPathComponent(name).path)
            report.orphanFiles += 1
        }

        // 有记录无文件：像素无法恢复，删记录
        let missingFiles = recorded.subtracting(onDisk)
        if !missingFiles.isEmpty {
            try dbPool.write { db in
                for name in missingFiles {
                    _ = try PhotoRecord.filter(Column("fileName") == name).deleteAll(db)
                }
            }
            report.orphanRecords = missingFiles.count
        }

        // 实况配对视频对账（决策 #2）：
        // ① 无记录引用的孤儿 .mov 删除；② 记录引用的 .mov 丢失时清空字段（原图仍可恢复）。
        let liveOnDisk = Set(names.filter { $0.hasSuffix(".mov") })
        let liveRecorded = Set(records.compactMap(\.liveVideoName))
        for name in liveOnDisk.subtracting(liveRecorded) {
            try fm.removeItem(atPath: directory.appendingPathComponent(name).path)
            report.orphanFiles += 1
        }
        let missingLive = liveRecorded.subtracting(liveOnDisk)
        if !missingLive.isEmpty {
            try dbPool.write { db in
                for record in records where record.liveVideoName.map({ missingLive.contains($0) }) == true {
                    var fixed = record
                    fixed.liveVideoName = nil
                    try fixed.update(db)
                }
            }
        }

        try Self.fullSync(directory: directory)
        return report
    }

    // MARK: - 一致性对账

    func verify() throws -> ConsistencyReport {
        var report = ConsistencyReport()
        let records = try dbPool.read { db in try PhotoRecord.fetchAll(db) }
        let names = try fm.contentsOfDirectory(atPath: directory.path)
        let onDisk = Set(names.filter(Self.isPhotoFile))
        let recorded = Set(records.map(\.fileName))

        report.recordCount = records.count
        report.fileCount = onDisk.count
        report.tmpCount = names.filter { $0.hasPrefix("tmp_") }.count
        report.recordsMissingFile = recorded.subtracting(onDisk).sorted()
        report.filesMissingRecord = onDisk.subtracting(recorded).sorted()

        for record in records where onDisk.contains(record.fileName) {
            let url = directory.appendingPathComponent(record.fileName)
            guard let data = try? Data(contentsOf: url),
                  data.count == record.byteSize,
                  Self.sha256Hex(data) == record.sha256
            else {
                report.corruptFiles.append(record.fileName)
                continue
            }
        }

        // 实况配对视频：记录声明但文件丢失（原图不受影响，字段由 recover() 清空）
        let liveOnDisk = Set(names.filter { $0.hasSuffix(".mov") })
        for record in records {
            if let name = record.liveVideoName, !liveOnDisk.contains(name) {
                report.liveVideosMissing.append(record.id)
            }
        }
        return report
    }

    // MARK: - 查询

    func count() throws -> Int {
        try dbPool.read { db in try PhotoRecord.fetchCount(db) }
    }

    func allPhotos() throws -> [PhotoRecord] {
        try dbPool.read { db in try PhotoRecord.filter(Column("deleted_at") == nil).order(Column("createdAt")).fetchAll(db) }
    }

    func recentlyDeletedPhotos() throws -> [PhotoRecord] {
        try dbPool.read { db in
            try PhotoRecord.filter(Column("deleted_at") != nil).order(Column("deleted_at").desc).fetchAll(db)
        }
    }

    func moveToRecentlyDeleted(id: String, at date: Date = .now) throws {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: id) else { throw StoreError.photoNotFound }
            record.deletedAt = date
            try record.update(db)
        }
    }

    func restoreRecentlyDeleted(id: String) throws {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: id), record.deletedAt != nil else {
                throw StoreError.photoNotFound
            }
            record.deletedAt = nil
            try record.update(db)
        }
    }

    @discardableResult
    func purgeExpiredDeleted(asOf date: Date = .now) throws -> Int {
        let cutoff = date.addingTimeInterval(-30 * 24 * 60 * 60)
        let expired = try dbPool.read { db in
            try PhotoRecord.filter(Column("deleted_at") != nil && Column("deleted_at") <= cutoff).fetchAll(db)
        }
        for record in expired { try deletePhoto(id: record.id) }
        return expired.count
    }

    /// 按 id 取单条（F4 冲扫按帧取原图）。
    func photo(id: String) throws -> PhotoRecord? {
        try dbPool.read { db in try PhotoRecord.fetchOne(db, key: id) }
    }

    @discardableResult
    func addMemoryEntry(photoID: String, memoryID: String?, text: String, stickers: [String]) throws -> MemoryEntry {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanStickers = stickers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanText.isEmpty || !cleanStickers.isEmpty else { throw MemoryEntryError.empty }
        guard cleanStickers.count <= 20 else { throw MemoryEntryError.tooManyStickers }
        guard cleanStickers.allSatisfy({ $0.count <= 24 }) else { throw MemoryEntryError.stickerTooLong }

        return try dbPool.write { db in
            guard try PhotoRecord.fetchOne(db, key: photoID) != nil else {
                throw StoreError.photoNotFound
            }
            var entry = MemoryEntry(
                photoID: photoID,
                memoryID: memoryID,
                createdAt: Date(),
                text: cleanText,
                stickers: cleanStickers
            )
            try entry.insert(db)
            entry.id = db.lastInsertedRowID
            return entry
        }
    }

    func memoryEntries(photoID: String) throws -> [MemoryEntry] {
        try dbPool.read { db in
            try MemoryEntry
                .filter(Column("photo_id") == photoID)
                .order(Column("id").desc)
                .fetchAll(db)
        }
    }

    func allMemoryEntries() throws -> [MemoryEntry] {
        try dbPool.read { db in
            try MemoryEntry.order(Column("id").desc).fetchAll(db)
        }
    }

    /// 只更新普通模式的非破坏性胶片参数；原图文件与校验值保持原样。
    func updateFilmSimulation(photoID: String, filmSimID: String?) throws -> PhotoRecord {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: photoID) else {
                throw StoreError.photoNotFound
            }
            record.filmSimID = filmSimID
            try record.update(db)
            return record
        }
    }

    /// 设置/清除收藏标记（图库 ♥；不影响文件与校验值）。
    @discardableResult
    func setFavorite(photoID: String, _ favorite: Bool) throws -> PhotoRecord {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: photoID) else {
                throw StoreError.photoNotFound
            }
            record.isFavorite = favorite
            try record.update(db)
            return record
        }
    }

    /// 写入半格「记录一下」旁注（§3.1：只存文字；空串归一为 nil）。
    @discardableResult
    func updateNote(photoID: String, note: String?) throws -> PhotoRecord {
        let cleaned = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: photoID) else {
                throw StoreError.photoNotFound
            }
            record.note = (cleaned?.isEmpty == false) ? cleaned : nil
            try record.update(db)
            return record
        }
    }

    /// 设置/清除半格同格分组 ID（「保存为 135 画幅」= 清掉分组）。
    @discardableResult
    func assignHalfframeGroup(photoID: String, groupID: String?) throws -> PhotoRecord {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: photoID) else {
                throw StoreError.photoNotFound
            }
            record.halfframeGroupID = groupID
            try record.update(db)
            return record
        }
    }

    /// 同格照片查询：按拍摄/落库时间升序（第一张在前）。
    func pairedPhotos(groupID: String) throws -> [PhotoRecord] {
        try dbPool.read { db in
            try PhotoRecord
                .filter(Column("halfframe_group_id") == groupID && Column("deleted_at") == nil)
                .order(Column("createdAt"))
                .fetchAll(db)
        }
    }

    /// 删除照片：记录 + 原图文件 + 实况配对视频一起移除（memory_entries 外键级联）。
    /// 供半格「放弃这张照片」；删除后目录 fsync，与保存同一持久化纪律。
    func deletePhoto(id: String) throws {
        guard let record = try photo(id: id) else { throw StoreError.photoNotFound }
        try dbPool.write { db in
            _ = try PhotoRecord.filter(Column("id") == id).deleteAll(db)
        }
        try? fm.removeItem(at: directory.appendingPathComponent(record.fileName))
        if let liveVideoName = record.liveVideoName {
            try? fm.removeItem(at: directory.appendingPathComponent(liveVideoName))
        }
        try? Self.fullSync(directory: directory)
    }

    /// 足迹点查询（决策 #22）：有经纬度的照片，按拍摄时间升序。
    func photosWithLocation() throws -> [PhotoRecord] {
        try dbPool.read { db in
            try PhotoRecord
                .filter(Column("latitude") != nil && Column("longitude") != nil && Column("deleted_at") == nil)
                .order(Column("createdAt"))
                .fetchAll(db)
        }
    }

    /// 地点名反解析缓存写回（决策 #22：缓存，不频繁反解析）。
    func updateLocationName(photoID: String, name: String) throws {
        try dbPool.write { db in
            guard var record = try PhotoRecord.fetchOne(db, key: photoID) else { return }
            record.locationName = name
            try record.update(db)
        }
    }

    /// 读照片文件字节。
    func loadData(_ record: PhotoRecord) throws -> Data {
        try Data(contentsOf: fileURL(for: record))
    }

    func fileURL(for record: PhotoRecord) -> URL {
        directory.appendingPathComponent(record.fileName)
    }

    /// 实况配对视频地址（无实况 = nil）。
    func liveVideoURL(for record: PhotoRecord) -> URL? {
        record.liveVideoName.map { directory.appendingPathComponent($0) }
    }

    // MARK: - 底层 I/O

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// AVCapturePhotoSettings 的实际输出可能是 JPEG；扩展名必须与字节格式一致。
    private static func fileExtension(for data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return "heic" }
        return type == UTType.jpeg.identifier ? "jpg" : "heic"
    }

    private static func isPhotoFile(_ name: String) -> Bool {
        name.hasSuffix(".heic") || name.hasSuffix(".jpg") || name.hasSuffix(".jpeg")
    }

    /// tmp 写入 + F_FULLFSYNC（供本类与 RollStore 成片落盘共用同一纪律）。
    static func writeWithFullSync(_ data: Data, to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw posixError("open(\(url.lastPathComponent))", errno) }
        defer { close(fd) }
        try data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            guard let base = ptr.baseAddress, !ptr.isEmpty else { return }
            var written = 0
            while written < ptr.count {
                let n = Darwin.write(fd, base.advanced(by: written), ptr.count - written)
                guard n > 0 else { throw posixError("write", errno) }
                written += n
            }
        }
        guard fcntl(fd, F_FULLFSYNC) == 0 else { throw posixError("F_FULLFSYNC(file)", errno) }
    }

    /// 目录 F_FULLFSYNC（持久化目录项；供本类与 RollStore 共用）。
    static func fullSync(directory: URL) throws {
        let fd = open(directory.path, O_RDONLY)
        guard fd >= 0 else { throw posixError("open(dir)", errno) }
        defer { close(fd) }
        guard fcntl(fd, F_FULLFSYNC) == 0 else { throw posixError("F_FULLFSYNC(dir)", errno) }
    }

    private static func posixError(_ operation: String, _ code: Int32) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: "\(operation) 失败（errno \(code)）"]
        )
    }
}
