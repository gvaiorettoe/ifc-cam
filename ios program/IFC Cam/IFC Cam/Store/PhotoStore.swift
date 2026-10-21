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
    var byteSize: Int
    var sha256: String
    var orientation: Int32
    var width: Int32
    var height: Int32
    /// 渲染期 EV 补偿（计划 F3）：拍摄期硬件承载时落盘 0；仅软件回落/后期重调时非零。
    var renderEVBias: Float
    /// 普通模式的非破坏性胶片选择；nil 表示无滤镜。胶片卷原片保持 nil。
    var filmSimID: String?

    static let databaseTableName = "photos"

    /// DB 列名对齐计划 B 的 SQLite schema（snake_case），Swift 侧保持 camelCase。
    enum CodingKeys: String, CodingKey {
        case id, fileName, createdAt, byteSize, sha256, orientation, width, height
        case renderEVBias = "render_ev_bias"
        case filmSimID = "film_sim_id"
    }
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
        try migrator.migrate(dbPool)
    }

    // MARK: - 保存

    @discardableResult
    func savePhoto(data: Data, orientation: Int32 = 1, width: Int32 = 0, height: Int32 = 0,
                   renderEVBias: Float = 0, filmSimID: String? = nil) throws -> PhotoRecord {
        let id = UUID().uuidString
        let fileName = "\(id).\(Self.fileExtension(for: data))"
        let tmpURL = directory.appendingPathComponent("tmp_\(id)")
        let finalURL = directory.appendingPathComponent(fileName)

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
            byteSize: data.count,
            sha256: Self.sha256Hex(data),
            orientation: orientation,
            width: width,
            height: height,
            renderEVBias: renderEVBias,
            filmSimID: filmSimID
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
        let names = try fm.contentsOfDirectory(atPath: directory.path)

        // tmp_* 残留：写入中途被杀，一律清除
        for name in names where name.hasPrefix("tmp_") {
            try fm.removeItem(atPath: directory.appendingPathComponent(name).path)
            report.removedTmpFiles += 1
        }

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
        return report
    }

    // MARK: - 查询

    func count() throws -> Int {
        try dbPool.read { db in try PhotoRecord.fetchCount(db) }
    }

    func allPhotos() throws -> [PhotoRecord] {
        try dbPool.read { db in try PhotoRecord.order(Column("createdAt")).fetchAll(db) }
    }

    /// 按 id 取单条（F4 冲扫按帧取原图）。
    func photo(id: String) throws -> PhotoRecord? {
        try dbPool.read { db in try PhotoRecord.fetchOne(db, key: id) }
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

    /// 读照片文件字节。
    func loadData(_ record: PhotoRecord) throws -> Data {
        try Data(contentsOf: fileURL(for: record))
    }

    func fileURL(for record: PhotoRecord) -> URL {
        directory.appendingPathComponent(record.fileName)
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
