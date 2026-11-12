//
//  ImportEngine.swift
//  IFC Cam
//
//  真实胶卷导入引擎（决策 D4/D5②/D9 + 待办清单 W5），UI-free、可全量单测：
//
//  - 排序：EXIF 拍摄时间（DateTimeOriginal）升序；无 EXIF 回退 PhotosPicker
//    itemIdentifier（PHAsset local id）字典序；再回退选择序号——三级全确定性。
//  - 可读后封卷：全部选中图先经 CGImageSource 缩略验证可解码，任何一张失败
//    指名报出，由界面层给重试/跳过/取消；全部可读才建卷。
//  - 手动翻正（2026-10-28）：不自动识别负片；仅为用户选定的照片生成正片展示副本。
//    原图字节永不动（铁律），展示文件落 rendered/，选择逐帧记录进 qcReasons。
//  - 草稿暂存：Documents/imports/draft-<id>/ 下 draft.json 清单 + 已暂存文件，
//    逐张落盘后更新清单；杀进程重启可续导（界面层提供继续/放弃）。
//  - 失联占位（D5②）：itemIdentifier 作为溯源随帧/草稿持久化；续导时无暂存字节
//    的槽位为占位（PhotosPicker 会话物不可跨启动重载），用户可重关联或移除该格。
//
//  画幅与容量（D4 容量放开）：整格/半格为预设（36 格 / 半格 36 格·72 张），
//  实际容量随导入张数伸展，硬上限 200 张（picker maxSelectionCount 与本引擎双层把关）。
//  导入即封卷、不调色：卷 kind=imported、status=developed，帧 renderStatus=rendered、
//  renderedPath 指向 rendered/ 下的展示文件（不走胶片管线）。
//
//  nonisolated：文件与数据库操作走既有 PhotoStore/RollStore 纪律（tmp→fsync→rename→提交）。
//

import Foundation
import GRDB
import ImageIO

// MARK: - 草稿模型

/// 一个导入槽位（选择序号稳定标识；跨杀进程保留）。
struct ImportDraftItem: Codable, Sendable, Equatable, Identifiable {
    /// 槽位号 = 选图顺序（0 起），草稿生命周期内不重排。
    var slot: Int
    /// PhotosPickerItem.itemIdentifier（PHAsset local id）溯源；系统未提供时 nil。
    var itemIdentifier: String?
    /// EXIF DateTimeOriginal（无则排序回退）。
    var exifDate: Date?
    /// 暂存原图文件名（草稿目录内）；nil = 未暂存（占位槽）。
    var originalFileName: String?
    /// 暂存展示文件名（原样或用户选择翻正）；nil 同上。
    var displayFileName: String?
    /// 用户是否选择为此照片生成翻正展示副本。
    var negative: Bool
    var width: Int
    var height: Int
    /// 拍摄方向 EXIF（PhotoStore 记录用）。
    var orientation: Int32

    var id: Int { slot }
    /// 已暂存 = 可直接封卷；未暂存 = 占位（待重关联或移除）。
    var isStaged: Bool { originalFileName != nil && displayFileName != nil }

    init(slot: Int, itemIdentifier: String?) {
        self.slot = slot
        self.itemIdentifier = itemIdentifier
        self.exifDate = nil
        self.originalFileName = nil
        self.displayFileName = nil
        self.negative = false
        self.width = 0
        self.height = 0
        self.orientation = 1
    }
}

enum ImportFrameSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case full, twin, panoramic, square, nikon
    var id: String { rawValue }
}

struct ImportArchiveMetadata: Codable, Sendable, Equatable {
    var stockID: String
    var frameSize: ImportFrameSize
    var filmInfo: String
    var camera: String
    var lens: String
    var meteringISO: Int?
    var shootStartedAt: Date?
    var shootEndedAt: Date?
    var shootLocation: String
    var devProcess: String
    var devMachine: String
    var devLab: String
    var labCompletedAt: Date?
    var notes: String

    init(stockID: String = "kodak-portra-400") {
        self.stockID = stockID
        self.frameSize = .full
        self.filmInfo = ""
        self.camera = ""
        self.lens = ""
        self.meteringISO = nil
        self.shootStartedAt = nil
        self.shootEndedAt = nil
        self.shootLocation = ""
        self.devProcess = RealFilmCatalog.all.first { $0.id == stockID }?.process ?? "C-41"
        self.devMachine = ""
        self.devLab = ""
        self.labCompletedAt = nil
        self.notes = ""
    }

    var stock: RealFilmSpec? {
        RealFilmCatalog.all.first { $0.id == stockID }
    }

    var hasValidDateRange: Bool {
        guard let shootStartedAt, let shootEndedAt else { return true }
        return shootEndedAt >= shootStartedAt
    }
}

/// 导入草稿清单（draft.json）。全部槽位 staged 方可封卷。
struct ImportDraft: Codable, Sendable, Equatable {
    var id: String
    var name: String
    var format: String          // 仅 full | twin 影响画格配对；其它尺寸存 metadata.frameSize
    var items: [ImportDraftItem]
    var createdAt: Date
    var metadata: ImportArchiveMetadata

    init(id: UUID = UUID(), name: String, format: FilmFormat, items: [ImportDraftItem]) {
        self.id = id.uuidString
        self.name = name
        self.format = format.rawValue
        self.items = items
        self.createdAt = .now
        self.metadata = ImportArchiveMetadata()
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, format, items, createdAt, metadata
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        format = try container.decode(String.self, forKey: .format)
        items = try container.decode([ImportDraftItem].self, forKey: .items)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        metadata = try container.decodeIfPresent(ImportArchiveMetadata.self, forKey: .metadata)
            ?? ImportArchiveMetadata()
    }

    var stagedCount: Int { items.filter(\.isStaged).count }
    /// 全部槽位有字节 = 草稿可封卷。
    var isComplete: Bool { !items.isEmpty && items.allSatisfy(\.isStaged) }
}

/// 单张导入失败（界面层指名展示：重试/跳过/取消）。
struct ImportItemFailure: Error, Sendable, Equatable {
    let slot: Int
    let itemIdentifier: String?
    let reason: String
}

enum ImportEngineError: Error, Equatable {
    /// 硬资源上限（200 张）。
    case overCapacity(count: Int)
    /// 封卷前仍有未暂存槽位（占位未处理）。
    case incompleteDraft(slots: [Int])
    /// 草稿目录残缺（清单在、文件不在）。
    case missingStagedFile(String)
    /// 拍摄结束时间早于开始时间。
    case invalidDateRange
}

// MARK: - ImportEngine

nonisolated final class ImportEngine: @unchecked Sendable {

    /// 硬资源上限：单卷最多 200 张（picker 层同步设 maxSelectionCount）。
    static let hardPhotoCap = 200
    /// 画幅预设：整格 36 格；半格 36 格（72 张）。
    static let presetCells = 36
    /// 手动翻正输入上限（控制内存；原图字节始终完整保留）。
    static let inversionMaxPixelSize = 2048

    let directory: URL
    private let fm = FileManager.default

    /// 生产：Documents/imports；测试注入临时目录。
    init(directory: URL) throws {
        self.directory = directory
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func production() -> ImportEngine? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return try? ImportEngine(directory: docs.appendingPathComponent("imports", isDirectory: true))
    }

    // MARK: - 纯函数：EXIF / 验证 / 排序

    /// EXIF DateTimeOriginal（"yyyy:MM:dd HH:mm:ss"）；无则 nil。
    /// 该字段是拍摄地的墙上时间、本身不带时区：有 OffsetTimeOriginal（EXIF 2.31，如 "+08:00"）
    /// 时按它换算绝对时刻，没有时按 defaultTimeZone（默认本机时区）理解。不能当 UTC：
    /// UTC+8 下 20:00 拍的照片会显示成次日 04:00（2026-11-10 审查实测）。
    /// 规则同 nextcloud/photos PR #3849、tasks-collector PR #311：
    /// https://github.com/nextcloud/photos/pull/3849
    /// https://github.com/dragonee/tasks-collector/pull/311
    static func exifDate(_ data: Data, defaultTimeZone: TimeZone = .current) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = (exif[kCGImagePropertyExifOffsetTimeOriginal] as? String)
            .flatMap(timeZone(exifOffset:)) ?? defaultTimeZone
        return formatter.date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// EXIF OffsetTime* 文本（"±HH:MM"）→ 固定偏移时区；格式不符返回 nil（调用方回落默认时区）。
    static func timeZone(exifOffset text: String) -> TimeZone? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        let digits = [1, 2, 4, 5]
        guard chars.count == 6, chars[0] == "+" || chars[0] == "-", chars[3] == ":",
              digits.allSatisfy({ chars[$0].isASCII && chars[$0].isNumber }),
              let hours = Int(String(chars[1...2])), let minutes = Int(String(chars[4...5])),
              hours <= 14, minutes < 60
        else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (chars[0] == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }

    /// 可解码验证（可读后封卷的「读」）：CGImageSource 缩略图创建成功即通过。
    static func validate(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
        ] as CFDictionary) != nil
    }

    /// 三级确定排序：EXIF 升序 → itemIdentifier 字典序 → 选择序号。
    static func ordered(_ items: [ImportDraftItem]) -> [ImportDraftItem] {
        items.sorted { lhs, rhs in
            switch (lhs.exifDate, rhs.exifDate) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            switch (lhs.itemIdentifier, rhs.itemIdentifier) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            return lhs.slot < rhs.slot
        }
    }

    /// 仅按用户选择生成展示字节；原图字节不碰，也不再自动识别负片。
    static func process(_ data: Data, inverted: Bool = false) throws -> (display: Data, negative: Bool) {
        guard inverted else { return (data, false) }
        let full = try ImageCodec.decodeThumbnail(data, maxPixelSize: inversionMaxPixelSize)
        let invertedImage = NegativeInversion.invert(full)
        return (try ImageCodec.encodeHEIF(invertedImage), true)
    }

    // MARK: - 草稿目录

    func draftDirectory(id: String) -> URL {
        directory.appendingPathComponent("draft-\(id)", isDirectory: true)
    }

    private func manifestURL(id: String) -> URL {
        draftDirectory(id: id).appendingPathComponent("draft.json")
    }

    /// 建新草稿（槽位只带选择序号与溯源 id，字节尚未暂存）。
    @discardableResult
    func beginDraft(name: String, format: FilmFormat, identifiers: [String?]) throws -> ImportDraft {
        guard identifiers.count <= Self.hardPhotoCap else {
            throw ImportEngineError.overCapacity(count: identifiers.count)
        }
        let draft = ImportDraft(
            name: name,
            format: format,
            items: identifiers.enumerated().map { ImportDraftItem(slot: $0.offset, itemIdentifier: $0.element) }
        )
        try fm.createDirectory(at: draftDirectory(id: draft.id), withIntermediateDirectories: true)
        try save(draft)
        return draft
    }

    /// 暂存一张：验证并保存原图及原样展示副本，默认不翻正。
    @discardableResult
    func stage(_ draft: ImportDraft, slot: Int, data: Data) throws -> ImportDraft {
        var draft = draft
        guard let index = draft.items.firstIndex(where: { $0.slot == slot }) else { return draft }
        guard Self.validate(data) else {
            throw ImportItemFailure(slot: slot, itemIdentifier: draft.items[index].itemIdentifier, reason: "undecodable")
        }
        let dir = draftDirectory(id: draft.id)
        let originalName = "original-\(slot).heic"
        let displayName = "display-\(slot).heic"
        try Self.stageFile(data, named: originalName, in: dir)
        let displayURL = dir.appendingPathComponent(displayName)
        if fm.fileExists(atPath: displayURL.path) { try fm.removeItem(at: displayURL) }
        try fm.linkItem(at: dir.appendingPathComponent(originalName), to: displayURL)
        try PhotoStore.fullSync(directory: dir)

        var item = draft.items[index]
        item.originalFileName = originalName
        item.displayFileName = displayName
        item.negative = false
        item.exifDate = Self.exifDate(data)
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            item.width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            item.height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            item.orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
        }
        draft.items[index] = item
        try save(draft)
        return draft
    }

    /// 更新草稿元数据；半格影响画格配对，其它尺寸只作档案记录。
    func update(
        _ draft: ImportDraft,
        name: String?,
        format: FilmFormat?,
        metadata: ImportArchiveMetadata? = nil
    ) throws -> ImportDraft {
        var draft = draft
        if let name { draft.name = name }
        if let format { draft.format = format.rawValue }
        if let metadata {
            draft.metadata = metadata
            draft.format = metadata.frameSize == .twin ? FilmFormat.twin.rawValue : FilmFormat.full.rawValue
        }
        try save(draft)
        return draft
    }

    @discardableResult
    func setInversion(_ draft: ImportDraft, slot: Int, inverted: Bool) throws -> ImportDraft {
        var draft = draft
        guard let index = draft.items.firstIndex(where: { $0.slot == slot }),
              draft.items[index].isStaged,
              draft.items[index].negative != inverted else { return draft }
        let item = draft.items[index]
        guard let originalName = item.originalFileName, let displayName = item.displayFileName else { return draft }
        let dir = draftDirectory(id: draft.id)
        let original = try Data(contentsOf: dir.appendingPathComponent(originalName))
        if inverted {
            let processed = try Self.process(original, inverted: true)
            try Self.stageFile(processed.display, named: displayName, in: dir)
        } else {
            let displayURL = dir.appendingPathComponent(displayName)
            if fm.fileExists(atPath: displayURL.path) { try fm.removeItem(at: displayURL) }
            try fm.linkItem(at: dir.appendingPathComponent(originalName), to: displayURL)
            try PhotoStore.fullSync(directory: dir)
        }
        draft.items[index].negative = inverted
        try save(draft)
        return draft
    }

    @discardableResult
    func setInversion(_ draft: ImportDraft, slots: [Int], inverted: Bool) throws -> ImportDraft {
        var draft = draft
        for slot in slots {
            draft = try setInversion(draft, slot: slot, inverted: inverted)
        }
        return draft
    }

    /// 重关联：占位槽换上新字节（等价 stage；溯源 id 保留旧的，新来源由调用层记录）。
    func reattach(_ draft: ImportDraft, slot: Int, data: Data, newIdentifier: String?) throws -> ImportDraft {
        var draft = try stage(draft, slot: slot, data: data)
        if let newIdentifier,
           let index = draft.items.firstIndex(where: { $0.slot == slot }) {
            draft.items[index].itemIdentifier = newIdentifier
            try save(draft)
        }
        return draft
    }

    /// 移除槽位（失联占位放弃该格；序号在封卷时才冻结，此处可压缩）。
    func dropSlot(_ draft: ImportDraft, slot: Int) throws -> ImportDraft {
        var draft = draft
        if let index = draft.items.firstIndex(where: { $0.slot == slot }) {
            let item = draft.items[index]
            let dir = draftDirectory(id: draft.id)
            if let name = item.originalFileName { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
            if let name = item.displayFileName { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
            draft.items.remove(at: index)
            try save(draft)
        }
        return draft
    }

    // MARK: - 草稿清单持久化

    func save(_ draft: ImportDraft) throws {
        let data = try JSONEncoder.importEncoder.encode(draft)
        let url = manifestURL(id: draft.id)
        try Self.atomicReplace(data, to: url)
        try PhotoStore.fullSync(directory: url.deletingLastPathComponent())
    }

    func loadDraft(id: String) throws -> ImportDraft? {
        let url = manifestURL(id: id)
        guard fm.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder.importDecoder.decode(ImportDraft.self, from: Data(contentsOf: url))
    }

    /// 启动扫描：唯一未完成的草稿（多个取最早创建）。
    func incompleteDraft() -> ImportDraft? {
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return nil }
        let drafts = names
            .filter { $0.hasPrefix("draft-") }
            .compactMap { try? loadDraft(id: String($0.dropFirst("draft-".count))) }
        return drafts.sorted { $0.createdAt < $1.createdAt }.first
    }

    /// 完成/放弃清理：整个草稿目录移除（含孤儿暂存文件）。
    func deleteDraft(_ draft: ImportDraft) {
        try? fm.removeItem(at: draftDirectory(id: draft.id))
        try? PhotoStore.fullSync(directory: directory)
    }

    // MARK: - 封卷（导入即封卷、不调色）

    /// 可读后封卷：全部槽位已暂存 + 暂存文件逐张复验可解码，才建卷。
    /// 原图进 PhotoStore（字节原样）、展示文件进 rendered/；卷+帧单事务提交。
    /// 返回新卷 id。
    @discardableResult
    func createRoll(from draft: ImportDraft, rollStore: RollStore, photoStore: PhotoStore) throws -> Int64 {
        let incomplete = draft.items.filter { !$0.isStaged }.map(\.slot)
        guard incomplete.isEmpty else { throw ImportEngineError.incompleteDraft(slots: incomplete) }
        guard draft.items.count <= Self.hardPhotoCap else {
            throw ImportEngineError.overCapacity(count: draft.items.count)
        }

        let ordered = Self.ordered(draft.items)
        let dir = draftDirectory(id: draft.id)

        // Validate one item at a time; retaining 200 originals and display copies
        // at once can exhaust memory before any durable write begins.
        // Downsampling guidance: https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/photokit
        for item in ordered {
            guard let originalName = item.originalFileName, let displayName = item.displayFileName,
                  let original = try? Data(contentsOf: dir.appendingPathComponent(originalName)),
                  fm.fileExists(atPath: dir.appendingPathComponent(displayName).path)
            else { throw ImportEngineError.missingStagedFile("slot \(item.slot)") }
            guard Self.validate(original) else {
                throw ImportItemFailure(slot: item.slot, itemIdentifier: item.itemIdentifier, reason: "undecodable")
            }
        }

        let perCell = draft.format == "twin" ? 2 : 1
        let cells = (ordered.count + perCell - 1) / perCell
        let presetCapacity = draft.metadata.stock?.exposures ?? Self.presetCells
        let capacity = min(max(presetCapacity, cells), Self.hardPhotoCap)
        let earliest = ordered.compactMap(\.exifDate).min()
        let metadata = draft.metadata
        let text: (String) -> String? = { value in
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }

        // 原图先入 PhotoStore（可靠保存纪律）；任一失败整体中止，卷/帧未建不留半成品。
        var prepared: [(item: ImportDraftItem, photoID: String, displayName: String)] = []
        var savedPhotoIDs: [String] = []
        var savedRenderedNames: [String] = []
        var committed = false
        defer {
            if !committed {
                for name in savedRenderedNames { rollStore.deleteRendered(name) }
                for id in savedPhotoIDs { try? photoStore.deletePhoto(id: id) }
            }
        }
        for item in ordered {
            guard let originalName = item.originalFileName, let displayName = item.displayFileName,
                  let original = try? Data(contentsOf: dir.appendingPathComponent(originalName)),
                  (item.negative == false || fm.fileExists(atPath: dir.appendingPathComponent(displayName).path))
            else { throw ImportEngineError.missingStagedFile("slot \(item.slot)") }
            let record = try photoStore.savePhoto(
                data: original, orientation: item.orientation,
                width: Int32(item.width), height: Int32(item.height),
                takenAt: item.exifDate   // 拍摄时间 = EXIF 原时间；无 EXIF 留 nil（未知日期，不冒充）
            )
            savedPhotoIDs.append(record.id)
            let renderedName: String
            if item.negative {
                guard let display = try? Data(contentsOf: dir.appendingPathComponent(displayName)) else {
                    throw ImportEngineError.missingStagedFile("slot \(item.slot)")
                }
                renderedName = try rollStore.saveRendered(display)
            } else {
                renderedName = try rollStore.linkUnmodifiedRendered(
                    originalURL: photoStore.directory.appendingPathComponent(record.fileName))
            }
            savedRenderedNames.append(renderedName)
            prepared.append((item, record.id, renderedName))
        }

        // 卷 + 帧单事务（同事务崩溃边界：要么整卷入架，要么不入）。
        let rollID = try rollStore.dbPool.write { db in
            var roll = Roll(
                name: draft.name, filmID: metadata.stock?.id, capacity: capacity,
                shotCount: ordered.count, status: "developed",
                kind: "imported", halfMode: draft.format,
                startedAt: earliest   // 无 EXIF 留 nil = 未知日期（W6：不用当前日期冒充）
            )
            roll.sealedAt = .now
            roll.developedAt = nil
            roll.filmStock = metadata.stock?.stock.displayName
            roll.filmInfo = text(metadata.filmInfo)
            roll.format = metadata.frameSize.rawValue
            roll.camera = text(metadata.camera)
            roll.shootStartedAt = metadata.shootStartedAt
            roll.shootEndedAt = metadata.shootEndedAt
            roll.lens = text(metadata.lens)
            roll.meteringISO = metadata.meteringISO
            roll.shootLocation = text(metadata.shootLocation)
            roll.devProcess = text(metadata.devProcess)
            roll.devMachine = text(metadata.devMachine)
            roll.devLab = text(metadata.devLab)
            roll.labCompletedAt = metadata.labCompletedAt
            roll.archiveNotes = text(metadata.notes)
            roll.pendingAdvance = 0
            roll.currentSeq = capacity + 1
            roll.currentSlot = "A"
            try roll.insert(db)
            if roll.id == nil { roll.id = db.lastInsertedRowID }
            guard let rollID = roll.id else { throw RollStoreError.insertNoID("rolls") }
            for (offset, entry) in prepared.enumerated() {
                var frame = Frame(
                    rollID: rollID,
                    seq: offset / perCell + 1,
                    photoID: entry.photoID,
                    halfType: draft.format,
                    halfSlot: perCell == 2 ? (offset % 2 == 0 ? "A" : "B") : "A",
                    ev: 0
                )
                frame.renderStatus = "rendered"
                frame.renderedPath = entry.displayName
                frame.qcReasons = entry.item.negative ? "import:negative-inverted" : "import:as-is"
                try frame.insert(db)
            }
            return rollID
        }
        committed = true
        return rollID
    }

    // MARK: - 底层

    /// 草稿暂存文件落盘（与 PhotoStore/RollStore 同一纪律；重试覆盖同槽同名文件）。
    private static func stageFile(_ data: Data, named name: String, in directory: URL) throws {
        try atomicReplace(data, to: directory.appendingPathComponent(name))
        try PhotoStore.fullSync(directory: directory)
    }

    /// tmp 写入 + F_FULLFSYNC → 原子替换（已存在则换）；rename 语义同 PhotoStore 纪律。
    private static func atomicReplace(_ data: Data, to url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent("tmp_\(UUID().uuidString)")
        try PhotoStore.writeWithFullSync(data, to: tmp)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } else {
            try FileManager.default.moveItem(at: tmp, to: url)
        }
    }
}

// MARK: - Codable 日期格式（跨进程稳定的 ISO8601）

private extension JSONEncoder {
    static var importEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var importDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
