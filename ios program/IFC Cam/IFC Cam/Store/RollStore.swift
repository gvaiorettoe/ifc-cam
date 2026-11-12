//
//  RollStore.swift
//  IFC Cam
//
//  计划 F4：rolls / frames / develop_tasks 三表持久化（字段对齐计划 B 的 SQLite schema）。
//
//  与 Web 计划 B 的两处落地差异（语义不变，已回填验证记录）：
//  ① 主键：Web 用 INTEGER 自增，此处同为 INTEGER 自增（GRDB didInsert 回填）；
//  ② render_status / rendered_path：Web 挂在 photos 表（frames→photos 整数外键），
//    iOS 照片由 PhotoStore 独立管理（UUID 主键、独立 sqlite），为避免跨库外键且
//    胶片模式下 帧:照片 恒 1:1，渲染状态与成片路径落在 frames 表——
//    单库单事务提交「帧结果 + 任务进度」，崩溃边界更硬。
//
//  渲染文件纪律与 PhotoStore 相同：tmp 写入 → F_FULLFSYNC → rename → 目录 fsync → DB 提交；
//  recover() 清 tmp、删孤儿成片、把「有记录无文件」的帧退回 pending 重渲。
//

import Foundation
import GRDB

// MARK: - 记录类型

/// rolls 表（计划 B schema，列名 snake_case）。
struct Roll: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: Int64?
    var name: String
    var kind: String              // shot | imported
    var filmID: String?
    var capacity: Int
    var shotCount: Int
    var status: String            // shooting | developing | developed
    var startedAt: Date?
    /// 封卷时间（W6 四类时间戳独立：拍摄/导入/封卷/冲洗）。导入卷 = 导入即封卷时刻。
    var sealedAt: Date?
    /// App 冲扫完成时间；用户填写的真实冲洗时间独立存 labCompletedAt。
    var developedAt: Date?
    var filmStock: String?
    var filmInfo: String?
    var format: String?
    var camera: String?
    var shootStartedAt: Date?
    var shootEndedAt: Date?
    var lens: String?
    var meteringISO: Int?
    var shootLocation: String?
    var devProcess: String?
    var devMachine: String?
    var devLab: String?
    var labCompletedAt: Date?
    var archiveNotes: String?
    var halfMode: String          // full | twin | note（决策 #29）
    var pendingAdvance: Int
    var currentSeq: Int
    var currentSlot: String       // A | B
    /// 回卷时只抽取一次；nil 表示不漏光，命中则为前 3 格之一。
    var lightLeakSeq: Int?
    var hasRewound: Bool

    static let databaseTableName = "rolls"

    /// 自增主键回填：insert 后 GRDB 经此回调写入 id（缺失则 id 恒 nil）。
    mutating func didInsert(with rowID: Int64, for column: String?) {
        id = rowID
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, capacity, status, format, camera, lens
        case filmID = "film_id"
        case shotCount = "shot_count"
        case startedAt = "started_at"
        case sealedAt = "sealed_at"
        case developedAt = "developed_at"
        case filmStock = "film_stock"
        case filmInfo = "film_info"
        case shootStartedAt = "shoot_started_at"
        case shootEndedAt = "shoot_ended_at"
        case meteringISO = "metering_iso"
        case shootLocation = "shoot_location"
        case devProcess = "dev_process"
        case devMachine = "dev_machine"
        case devLab = "dev_lab"
        case labCompletedAt = "lab_completed_at"
        case archiveNotes = "archive_notes"
        case halfMode = "half_mode"
        case pendingAdvance = "pending_advance"
        case currentSeq = "current_seq"
        case currentSlot = "current_slot"
        case lightLeakSeq = "light_leak_seq"
        case hasRewound = "has_rewound"
    }

    /// 新建拍摄卷（F4 验证用最小入口；完整拍摄流程在 iOS 完整版接入）。
    init(id: Int64? = nil, name: String, filmID: String?, capacity: Int, shotCount: Int = 0,
         status: String = "shooting", kind: String = "shot", halfMode: String = "full",
         startedAt: Date? = .now) {
        self.id = id
        self.name = name
        self.kind = kind
        self.filmID = filmID
        self.capacity = capacity
        self.shotCount = shotCount
        self.status = status
        self.startedAt = startedAt
        self.sealedAt = nil
        self.developedAt = nil
        self.filmStock = nil
        self.filmInfo = nil
        self.format = nil
        self.camera = nil
        self.shootStartedAt = nil
        self.shootEndedAt = nil
        self.lens = nil
        self.meteringISO = nil
        self.shootLocation = nil
        self.devProcess = nil
        self.devMachine = nil
        self.devLab = nil
        self.labCompletedAt = nil
        self.archiveNotes = nil
        self.halfMode = halfMode
        self.pendingAdvance = 0
        self.currentSeq = 1
        self.currentSlot = "A"
        self.lightLeakSeq = nil
        self.hasRewound = false
    }
}

/// frames 表（计划 B schema + iOS 落地列 render_status / rendered_path / qc_reasons）。
struct Frame: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: Int64?
    var rollID: Int64
    var seq: Int
    /// iOS 落地：PhotoStore 的照片 UUID（Web 为 photos 整数外键）。
    var photoID: String?
    var halfType: String          // full | twin | note
    var halfSlot: String?         // A | B（整格恒 "A"，入库不写 NULL 保证排序确定）
    var note: String?
    var noteStatus: String        // blank | written
    var archiveNote: String?
    var ev: Double                // 软件侧 EV（= EVCompensation renderBias，硬件承载时为 0）
    /// pending | rendered | degraded | failed（rendered/degraded 跳过重试——不覆盖已验证成片）。
    var renderStatus: String
    /// rendered/ 目录下的成片文件名（非绝对路径，目录可整体搬迁）。
    var renderedPath: String?
    /// 降级/失败原因留档（分隔符连接；对齐 Web qc_reasons）。
    var qcReasons: String?

    static let databaseTableName = "frames"

    mutating func didInsert(with rowID: Int64, for column: String?) {
        id = rowID
    }

    enum CodingKeys: String, CodingKey {
        case id, seq, note, ev
        case rollID = "roll_id"
        case photoID = "photo_id"
        case halfType = "half_type"
        case halfSlot = "half_slot"
        case noteStatus = "note_status"
        case archiveNote = "archive_note"
        case renderStatus = "render_status"
        case renderedPath = "rendered_path"
        case qcReasons = "qc_reasons"
    }

    init(id: Int64? = nil, rollID: Int64, seq: Int, photoID: String?,
         halfType: String = "full", halfSlot: String? = "A", ev: Double = 0) {
        self.id = id
        self.rollID = rollID
        self.seq = seq
        self.photoID = photoID
        self.halfType = halfType
        self.halfSlot = halfSlot
        self.note = nil
        self.noteStatus = "blank"
        self.archiveNote = nil
        self.ev = ev
        self.renderStatus = "pending"
        self.renderedPath = nil
        self.qcReasons = nil
    }
}

/// develop_tasks 表（计划 B schema 原样）。
struct DevelopTask: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var id: Int64?
    var rollID: Int64
    var status: String            // queued | running | done | failed
    var total: Int
    var doneCount: Int
    var failedCount: Int
    var error: String?
    var createdAt: Date
    var updatedAt: Date

    static let databaseTableName = "develop_tasks"

    mutating func didInsert(with rowID: Int64, for column: String?) {
        id = rowID
    }

    enum CodingKeys: String, CodingKey {
        case id, status, total, error
        case rollID = "roll_id"
        case doneCount = "done_count"
        case failedCount = "failed_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(id: Int64? = nil, rollID: Int64, total: Int, status: String = "queued") {
        self.id = id
        self.rollID = rollID
        self.status = status
        self.total = total
        self.doneCount = 0
        self.failedCount = 0
        self.error = nil
        self.createdAt = .now
        self.updatedAt = .now
    }
}

// MARK: - RollStore

/// RollStore 通用错误。
enum RollStoreError: Error, Equatable {
    /// 插入后未能取得自增主键（didInsert 与 lastInsertedRowID 兜底同时失效）。
    case insertNoID(String)
}

/// 胶卷业务持久化（rolls/frames/develop_tasks）+ rendered/ 成片目录。
/// nonisolated：GRDB DatabasePool 自身线程安全（WAL），不占主 Actor（同 PhotoStore 纪律）。
nonisolated final class RollStore: @unchecked Sendable {

    let directory: URL
    let dbPool: DatabasePool
    private let fm = FileManager.default

    /// 成片目录（directory/rendered/）。
    var renderedDirectory: URL {
        directory.appendingPathComponent("rendered", isDirectory: true)
    }

    init(directory: URL) throws {
        self.directory = directory
        // 局部变量：dbPool 未初始化前不能用 self.renderedDirectory
        let renderedDir = directory.appendingPathComponent("rendered", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try fm.createDirectory(at: renderedDir, withIntermediateDirectories: true)
        dbPool = try DatabasePool(path: directory.appendingPathComponent("rolls.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_rolls_frames_tasks") { db in
            try db.create(table: "rolls") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("film_id", .text)
                t.column("capacity", .integer).notNull().defaults(to: 36)
                t.column("shot_count", .integer).notNull().defaults(to: 0)
                t.column("status", .text).notNull().defaults(to: "shooting")
                t.column("started_at", .datetime)
                t.column("developed_at", .datetime)
                t.column("film_stock", .text)
                t.column("film_info", .text)
                t.column("format", .text)
                t.column("camera", .text)
                t.column("shoot_started_at", .datetime)
                t.column("dev_process", .text)
                t.column("dev_machine", .text)
                t.column("dev_lab", .text)
                t.column("half_mode", .text).notNull().defaults(to: "full")
                t.column("pending_advance", .integer).notNull().defaults(to: 0)
                t.column("current_seq", .integer).notNull().defaults(to: 1)
                t.column("current_slot", .text).notNull().defaults(to: "A")
            }
            try db.create(table: "frames") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("roll_id", .integer).notNull()
                t.column("seq", .integer).notNull()
                t.column("photo_id", .text)
                t.column("half_type", .text).notNull().defaults(to: "full")
                t.column("half_slot", .text)
                t.column("note", .text)
                t.column("note_status", .text).notNull().defaults(to: "blank")
                t.column("archive_note", .text)
                t.column("ev", .real).notNull().defaults(to: 0)
                t.column("render_status", .text).notNull().defaults(to: "pending")
                t.column("rendered_path", .text)
                t.column("qc_reasons", .text)
            }
            try db.create(table: "develop_tasks") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("roll_id", .integer).notNull()
                t.column("status", .text).notNull().defaults(to: "queued")
                t.column("total", .integer).notNull().defaults(to: 0)
                t.column("done_count", .integer).notNull().defaults(to: 0)
                t.column("failed_count", .integer).notNull().defaults(to: 0)
                t.column("error", .text)
                t.column("created_at", .datetime).notNull()
                t.column("updated_at", .datetime).notNull()
            }
        }
        // W6：封卷时间独立于冲洗完成时间（四类时间戳独立：拍摄/导入/封卷/冲洗）。
        migrator.registerMigration("v2_roll_sealed_at") { db in
            try db.alter(table: "rolls") { t in
                t.add(column: "sealed_at", .datetime)
            }
        }
        migrator.registerMigration("v3_rewind_light_leak") { db in
            try db.alter(table: "rolls") { t in
                t.add(column: "light_leak_seq", .integer)
                t.add(column: "has_rewound", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("v4_roll_shelf_order") { db in
            try db.alter(table: "rolls") { t in
                t.add(column: "shelf_order", .integer)
            }
            // 与迁移前 RollLibrary 的 id 倒序一致：最新卷仍排在最前。
            try db.execute(sql: "UPDATE rolls SET shelf_order = -id")
        }
        migrator.registerMigration("v5_import_archive_metadata") { db in
            try db.alter(table: "rolls") { t in
                t.add(column: "shoot_ended_at", .datetime)
                t.add(column: "lens", .text)
                t.add(column: "metering_iso", .integer)
                t.add(column: "shoot_location", .text)
                t.add(column: "lab_completed_at", .datetime)
                t.add(column: "archive_notes", .text)
            }
        }
        try migrator.migrate(dbPool)
    }

    // MARK: - rolls

    @discardableResult
    func insertRoll(_ roll: Roll) throws -> Int64 {
        var roll = roll
        try dbPool.write { db in
            let nextOrder = try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MIN(shelf_order), 0) - 1 FROM rolls"
            ) ?? -1
            try roll.insert(db)
            // didInsert 未触发时兜底：rowid 表可直接取 lastInsertedRowID
            if roll.id == nil { roll.id = db.lastInsertedRowID }
            guard let id = roll.id else { throw RollStoreError.insertNoID("rolls") }
            try db.execute(
                sql: "UPDATE rolls SET shelf_order = ? WHERE id = ?",
                arguments: [nextOrder, id]
            )
        }
        guard let id = roll.id else {
            throw RollStoreError.insertNoID("rolls")
        }
        return id
    }

    func roll(_ id: Int64) throws -> Roll? {
        try dbPool.read { db in try Roll.fetchOne(db, key: id) }
    }

    func listRolls(kind: String? = nil) throws -> [Roll] {
        try dbPool.read { db in
            var request = Roll.order(Column("id"))
            if let kind { request = request.filter(Column("kind") == kind) }
            return try request.fetchAll(db)
        }
    }

    /// 仅胶卷架使用用户排序；同步、导出等其他调用方保留 listRolls 的 id 顺序。
    func listRollsForShelf() throws -> [Roll] {
        try dbPool.read { db in
            try Roll.order(Column("shelf_order"), Column("id").desc).fetchAll(db)
        }
    }

    func updateRoll(_ roll: Roll) throws {
        try dbPool.write { db in try roll.update(db) }
    }

    /// 一次事务保存完整顺序；任一数据库错误都会回滚整批修改。
    func updateShelfOrder(orderedRollIDs: [Int64]) throws {
        try dbPool.write { db in
            for (index, id) in orderedRollIDs.enumerated() {
                try db.execute(
                    sql: "UPDATE rolls SET shelf_order = ? WHERE id = ?",
                    arguments: [index, id]
                )
            }
        }
    }

    // MARK: - frames

    @discardableResult
    func insertFrame(_ frame: Frame) throws -> Int64 {
        var frame = frame
        try dbPool.write { db in
            try frame.insert(db)
            if frame.id == nil { frame.id = db.lastInsertedRowID }
        }
        guard let id = frame.id else {
            throw RollStoreError.insertNoID("frames")
        }
        return id
    }

    func frame(_ id: Int64) throws -> Frame? {
        try dbPool.read { db in try Frame.fetchOne(db, key: id) }
    }

    /// 按 seq, half_slot 排序返回——画格序永不重排（spec §3.4）。
    func frames(rollID: Int64) throws -> [Frame] {
        try dbPool.read { db in
            try Frame
                .filter(Column("roll_id") == rollID)
                .order(Column("seq"), Column("half_slot"))
                .fetchAll(db)
        }
    }

    func updateFrame(_ frame: Frame) throws {
        try dbPool.write { db in try frame.update(db) }
    }

    // MARK: - 旁注（决策 #29 / #31）

    /// 写随手记文字：A/B 共用一条、存于调用方给的帧（界面层负责传 A 帧）。
    /// 只存识别后的文字，语音从不落库（决策 #31）。
    func writeNote(frameID: Int64, text: String) throws {
        try dbPool.write { db in
            guard var frame = try Frame.fetchOne(db, key: frameID) else { return }
            frame.note = text
            frame.noteStatus = text.isEmpty ? "blank" : "written"
            try frame.update(db)
        }
    }

    /// 封卷后追加「档案备注」：不动原随手记文字，追加到 archive_note（决策 #29）。
    func appendArchiveNote(frameID: Int64, text: String) throws {
        guard !text.isEmpty else { return }
        try dbPool.write { db in
            guard var frame = try Frame.fetchOne(db, key: frameID) else { return }
            if let existing = frame.archiveNote, !existing.isEmpty {
                frame.archiveNote = existing + "\n" + text
            } else {
                frame.archiveNote = text
            }
            try frame.update(db)
        }
    }

    // MARK: - develop_tasks

    @discardableResult
    func createDevelopTask(_ task: DevelopTask) throws -> Int64 {
        var task = task
        try dbPool.write { db in
            try task.insert(db)
            if task.id == nil { task.id = db.lastInsertedRowID }
        }
        guard let id = task.id else {
            throw RollStoreError.insertNoID("develop_tasks")
        }
        return id
    }

    func developTask(_ id: Int64) throws -> DevelopTask? {
        try dbPool.read { db in try DevelopTask.fetchOne(db, key: id) }
    }

    func latestDevelopTask(rollID: Int64) throws -> DevelopTask? {
        try dbPool.read { db in
            try DevelopTask
                .filter(Column("roll_id") == rollID)
                .order(Column("id").desc)
                .fetchOne(db)
        }
    }

    func updateDevelopTask(_ task: DevelopTask) throws {
        try dbPool.write { db in try task.update(db) }
    }

    /// 重启续冲语义（技术修正 #4）：queued 从未开始、running 视为中断，都要重新入队。
    func unfinishedDevelopTasks() throws -> [DevelopTask] {
        try dbPool.read { db in
            try DevelopTask
                .filter(["queued", "running"].contains(Column("status")))
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    // MARK: - 冲扫事务原语（DevelopRunner 专用）

    /// 拍后预渲染只提交画格，不创建或推进任务。封卷后到达的旧结果一律拒绝，
    /// 防止封卷／漏光判定与在途预渲染竞争时写回过期成片。
    @discardableResult
    func commitPreRenderedFrame(frameID: Int64, renderStatus: String,
                                renderedPath: String, qcReasons: [String]) throws -> Bool {
        try dbPool.write { db in
            guard var frame = try Frame.fetchOne(db, key: frameID),
                  frame.renderStatus == "pending",
                  let roll = try Roll.fetchOne(db, key: frame.rollID),
                  roll.status == "shooting" else { return false }
            frame.renderStatus = renderStatus
            frame.renderedPath = renderedPath
            frame.qcReasons = qcReasons.isEmpty ? nil : qcReasons.joined(separator: "; ")
            try frame.update(db)
            return true
        }
    }

    /// 整卷任务开始时以画格真实状态重建计数，覆盖预渲染与封卷并发提交的边界。
    func rebaseFullTaskProgress(taskID: Int64, frames: [Frame]) throws {
        try dbPool.write { db in
            guard var task = try DevelopTask.fetchOne(db, key: taskID),
                  task.total == frames.count else { return }
            task.doneCount = frames.filter { ["rendered", "degraded"].contains($0.renderStatus) }.count
            task.failedCount = 0
            task.updatedAt = .now
            try task.update(db)
        }
    }

    /// 漏光等封卷效果需要重新渲染时，使旧画格失效；调用方在事务成功后删除旧文件。
    @discardableResult
    func invalidateRenderedFrame(frameID: Int64) throws -> String? {
        try dbPool.write { db in
            guard var frame = try Frame.fetchOne(db, key: frameID) else { return nil }
            let oldPath = frame.renderedPath
            frame.renderStatus = "pending"
            frame.renderedPath = nil
            frame.qcReasons = nil
            try frame.update(db)
            return oldPath
        }
    }

    /// 帧结果 + 任务进度单事务提交——崩溃边界：要么都落库，要么都不落。
    func commitFrameResult(frameID: Int64, renderStatus: String, renderedPath: String?,
                           qcReasons: [String], taskID: Int64, renderedOK: Bool) throws {
        try dbPool.write { db in
            guard var frame = try Frame.fetchOne(db, key: frameID),
                  var task = try DevelopTask.fetchOne(db, key: taskID) else { return }
            frame.renderStatus = renderStatus
            frame.renderedPath = renderedPath
            frame.qcReasons = qcReasons.isEmpty ? nil : qcReasons.joined(separator: "; ")
            if renderedOK {
                task.doneCount += 1
            } else {
                task.failedCount += 1
            }
            task.updatedAt = .now
            try frame.update(db)
            try task.update(db)
        }
    }

    /// 任务收尾 + 卷转 developed，同事务。
    func completeTaskAndRoll(taskID: Int64, rollID: Int64) throws {
        try dbPool.write { db in
            guard var task = try DevelopTask.fetchOne(db, key: taskID),
                  var roll = try Roll.fetchOne(db, key: rollID) else { return }
            task.status = "done"
            task.updatedAt = .now
            roll.status = "developed"
            roll.developedAt = .now   // 冲洗完成时间（封卷时间在入队时记 sealed_at）
            try task.update(db)
            try roll.update(db)
        }
    }

    func markTaskRunning(_ taskID: Int64) throws {
        try dbPool.write { db in
            guard var task = try DevelopTask.fetchOne(db, key: taskID) else { return }
            task.status = "running"
            task.updatedAt = .now
            try task.update(db)
        }
    }

    func markTaskFailed(_ taskID: Int64, error: String) throws {
        try dbPool.write { db in
            guard var task = try DevelopTask.fetchOne(db, key: taskID) else { return }
            task.status = "failed"
            task.error = error
            task.updatedAt = .now
            try task.update(db)
        }
    }

    // MARK: - 成片文件（与 PhotoStore 同一套落盘纪律）

    /// tmp 写入 + F_FULLFSYNC → rename 正式名 + 目录 fsync。返回文件名。
    func saveRendered(_ data: Data) throws -> String {
        let name = "\(UUID().uuidString).heic"
        let tmpURL = renderedDirectory.appendingPathComponent("tmp_\(UUID().uuidString)")
        let finalURL = renderedDirectory.appendingPathComponent(name)
        try PhotoStore.writeWithFullSync(data, to: tmpURL)
        try fm.moveItem(at: tmpURL, to: finalURL)
        try PhotoStore.fullSync(directory: renderedDirectory)
        return name
    }

    /// Unmodified imported images share the durable original inode. Removing either
    /// directory entry leaves the other intact, so no second full-size copy is needed.
    func linkUnmodifiedRendered(originalURL: URL) throws -> String {
        let name = "\(UUID().uuidString).\(originalURL.pathExtension)"
        try fm.linkItem(at: originalURL, to: renderedDirectory.appendingPathComponent(name))
        try PhotoStore.fullSync(directory: renderedDirectory)
        return name
    }

    /// DB 提交失败时回滚已落盘成片。
    func deleteRendered(_ name: String) {
        try? fm.removeItem(at: renderedDirectory.appendingPathComponent(name))
        try? PhotoStore.fullSync(directory: renderedDirectory)
    }

    // MARK: - 整卷删除（胶卷架长按/左滑删除，2026-10-26 用户要求）

    /// 删除整卷：develop_tasks + frames + rolls 行同一事务删除。
    /// 返回需要落盘清理的成片文件名与照片 UUID（照片文件在独立 PhotoStore，
    /// 跨库外键由会话层协调删除；个别文件删除失败由各库 recover() 兜底清孤儿）。
    @discardableResult
    func deleteRoll(rollID: Int64) throws -> (renderedNames: [String], photoIDs: [String]) {
        try dbPool.write { db in
            let frames = try Frame.filter(Column("roll_id") == rollID).fetchAll(db)
            let renderedNames = frames.compactMap(\.renderedPath)
            let photoIDs = frames.compactMap(\.photoID)
            _ = try DevelopTask.filter(Column("roll_id") == rollID).deleteAll(db)
            _ = try Frame.filter(Column("roll_id") == rollID).deleteAll(db)
            _ = try Roll.filter(Column("id") == rollID).deleteAll(db)
            return (renderedNames, photoIDs)
        }
    }

    // MARK: - 启动恢复

    /// 清 tmp 残留；删「有文件无帧引用」的孤儿成片；「有引用无文件」的帧退回 pending 重渲。
    @discardableResult
    func recover() throws -> (removedTmp: Int, orphanRenders: Int, resetFrames: Int) {
        var removedTmp = 0
        var orphanRenders = 0
        var resetFrames = 0
        let names = try fm.contentsOfDirectory(atPath: renderedDirectory.path)

        for name in names where name.hasPrefix("tmp_") {
            try fm.removeItem(at: renderedDirectory.appendingPathComponent(name))
            removedTmp += 1
        }

        let frames = try dbPool.read { db in
            try Frame.filter(Column("rendered_path") != nil).fetchAll(db)
        }
        let referenced = Set(frames.compactMap(\.renderedPath))
        let imageNames = Set(names.filter {
            ["heic", "heif", "jpg", "jpeg", "png", "tif", "tiff"].contains(
                URL(fileURLWithPath: $0).pathExtension.lowercased())
        })
        for name in imageNames where !referenced.contains(name) {
            try fm.removeItem(at: renderedDirectory.appendingPathComponent(name))
            orphanRenders += 1
        }

        let onDisk = imageNames
        let dangling = frames.filter { $0.renderedPath.map { !onDisk.contains($0) } ?? false }
        if !dangling.isEmpty {
            try dbPool.write { db in
                for var frame in dangling {
                    frame.renderStatus = "pending"
                    frame.renderedPath = nil
                    frame.qcReasons = nil
                    try frame.update(db)
                }
            }
            resetFrames = dangling.count
        }

        try? PhotoStore.fullSync(directory: renderedDirectory)
        return (removedTmp, orphanRenders, resetFrames)
    }
}
