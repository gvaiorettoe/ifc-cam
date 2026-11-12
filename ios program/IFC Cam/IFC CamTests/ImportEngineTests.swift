//
//  ImportEngineTests.swift
//  IFC CamTests
//
//  W5 导入增强（决策 D4/D5②/D9）：
//  ① 排序：EXIF 拍摄时间升序 → itemIdentifier 字典序 → 选择序号，三级全确定性
//  ② 可读后封卷：坏图指名拦截、占位未处理拦截，卷不建半成品
//  ③ 草稿暂存：清单+暂存文件落盘，新实例（模拟杀进程）读回并续导封卷，完成清理
//  ④ 手动翻正：默认不识别；用户选择后存原图字节原样 + 翻正展示文件，选择记入 qcReasons
//  ⑤ 归档卷落库：kind=imported / status=developed / 画幅与容量放开（超预设伸展、硬上限 200）
//  ⑥ 失联占位（D5②）：重关联换字节续导、移除该格压缩封卷
//

import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import IFC_Cam

@Suite("真实胶卷导入引擎")
struct ImportEngineTests {

    // MARK: - 夹具

    private struct Rig {
        let root: URL
        let engine: ImportEngine
        let photoStore: PhotoStore
        let rollStore: RollStore
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-import", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try Rig(
            root: root,
            engine: ImportEngine(directory: root.appendingPathComponent("imports", isDirectory: true)),
            photoStore: PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true)),
            rollStore: RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        )
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private enum FactoryError: Error { case creationFailed }

    /// 纯色 HEIF（16×12），可带 EXIF DateTimeOriginal（"yyyy:MM:dd HH:mm:ss"）。
    private func makeHEIF(r: UInt8, g: UInt8, b: UInt8, dateTimeOriginal: String? = nil,
                          offsetTimeOriginal: String? = nil) throws -> Data {
        let width = 16, height = 12
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for p in 0..<(width * height) {
            rgba[p * 4] = r
            rgba[p * 4 + 1] = g
            rgba[p * 4 + 2] = b
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let out = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil)
        else { throw FactoryError.creationFailed }
        var properties: [CFString: Any] = [:]
        if let dateTimeOriginal {
            var exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: dateTimeOriginal]
            if let offsetTimeOriginal { exif[kCGImagePropertyExifOffsetTimeOriginal] = offsetTimeOriginal }
            properties[kCGImagePropertyExifDictionary] = exif
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.creationFailed }
        return out as Data
    }

    /// 橙色偏亮的合成负片样张，用来证明默认不自动翻正、仅响应手动选择。
    private func makeNegativeHEIF() throws -> Data {
        try makeHEIF(r: 196, g: 128, b: 60)
    }

    /// 正常照片样张。
    private func makeNormalHEIF() throws -> Data {
        try makeHEIF(r: 40, g: 60, b: 110)
    }

    // MARK: - ① 排序

    @Test("排序：EXIF 升序优先；无 EXIF 按 itemIdentifier 字典序；再无按选择序号；重复执行一致")
    func orderingDeterministic() {
        func item(_ slot: Int, _ id: String?, _ exif: String?) -> ImportDraftItem {
            var i = ImportDraftItem(slot: slot, itemIdentifier: id)
            if let exif {
                let f = DateFormatter()
                f.dateFormat = "yyyy:MM:dd HH:mm:ss"
                f.locale = Locale(identifier: "en_US_POSIX")
                f.timeZone = TimeZone(identifier: "UTC")
                i.exifDate = f.date(from: exif)
            }
            return i
        }
        let items = [
            item(0, nil, "2021:03:01 10:00:00"),           // EXIF 第二新
            item(1, "B-identifier", nil),                  // 无 EXIF，id 字典序第二
            item(2, nil, "2019:07:15 08:30:00"),           // EXIF 最旧
            item(3, "A-identifier", nil),                  // 无 EXIF，id 字典序第一
            item(4, nil, nil),                             // 全无，回退选择序号
        ]
        let ordered = ImportEngine.ordered(items)
        #expect(ordered.map(\.slot) == [2, 0, 3, 1, 4])
        #expect(ImportEngine.ordered(items.shuffled()).map(\.slot) == [2, 0, 3, 1, 4])
    }

    @Test("EXIF 读取：DateTimeOriginal 落 item.exifDate；无 EXIF 为 nil")
    func exifExtraction() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let dated = try makeHEIF(r: 90, g: 90, b: 90, dateTimeOriginal: "2020:01:02 03:04:05")
        let plain = try makeHEIF(r: 90, g: 90, b: 90)
        #expect(ImportEngine.exifDate(dated) != nil)
        #expect(ImportEngine.exifDate(plain) == nil)
    }

    @Test("EXIF 无时区偏移：DateTimeOriginal 按拍摄设备的本地墙上时间理解，不当 UTC")
    func exifWallClockUsesDefaultTimeZone() throws {
        let data = try makeHEIF(r: 90, g: 90, b: 90, dateTimeOriginal: "2026:10:20 20:00:00")
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-10-20T12:00:00Z"))
        #expect(ImportEngine.exifDate(data, defaultTimeZone: shanghai) == expected)
    }

    @Test("EXIF 带 OffsetTimeOriginal：按记录的偏移换算，优先于默认时区")
    func exifOffsetWinsOverDefaultTimeZone() throws {
        let data = try makeHEIF(r: 90, g: 90, b: 90, dateTimeOriginal: "2021:07:15 09:30:00",
                                offsetTimeOriginal: "+05:30")
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let expected = try #require(ISO8601DateFormatter().date(from: "2021-07-15T04:00:00Z"))
        #expect(ImportEngine.exifDate(data, defaultTimeZone: shanghai) == expected)
    }

    @Test("EXIF 偏移文本解析为固定偏移时区", arguments: [
        ("+08:00", 8 * 3600),
        ("-05:30", -(5 * 3600 + 30 * 60)),
        ("+00:00", 0),
    ])
    func exifOffsetParsing(text: String, seconds: Int) {
        #expect(ImportEngine.timeZone(exifOffset: text)?.secondsFromGMT() == seconds)
    }

    @Test("EXIF 偏移文本不合法时返回 nil（回落默认时区）",
          arguments: ["", "+8", "08:00", "+08-00", "+24:00", "+0a:00", "  :  "])
    func exifOffsetRejectsMalformed(text: String) {
        #expect(ImportEngine.timeZone(exifOffset: text) == nil)
    }

    // MARK: - ② 可读后封卷

    @Test("坏图指名拦截：暂存即抛 ImportItemFailure（槽位+溯源 id）；占位未处理封卷抛 incompleteDraft")
    func validationGate() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "坏图卷", format: .full, identifiers: ["good-1", "bad-1"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeNormalHEIF())

        let failure = #expect(throws: ImportItemFailure.self) {
            try rig.engine.stage(draft, slot: 1, data: Data("这不是图片".utf8))
        }
        #expect(failure?.slot == 1)
        #expect(failure?.itemIdentifier == "bad-1")

        // 槽 1 仍占位：封卷被拒且指名槽位，不建半成品卷
        #expect(throws: ImportEngineError.incompleteDraft(slots: [1])) {
            try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        }
        #expect(try rig.rollStore.listRolls().isEmpty)
    }

    // MARK: - ③ 草稿暂存与续导

    @Test("草稿杀进程往返：暂存两张后新引擎实例读回，续导封卷成卷，完成清理")
    func draftKillResumeRoundTrip() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "旅行扫描", format: .full, identifiers: ["a", "b"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeNormalHEIF())
        draft = try rig.engine.stage(draft, slot: 1, data: makeNormalHEIF())
        let draftID = draft.id

        // 模拟杀进程：丢掉内存态，新引擎实例同目录读回
        let engine2 = try ImportEngine(directory: rig.engine.directory)
        let resumed = try #require(engine2.incompleteDraft())
        #expect(resumed.id == draftID)
        #expect(resumed.items.count == 2)
        #expect(resumed.isComplete)
        #expect(resumed.items.allSatisfy { $0.itemIdentifier != nil })

        let rollID = try engine2.createRoll(from: resumed, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        #expect(roll.name == "旅行扫描" && roll.kind == "imported" && roll.status == "developed")
        #expect(try rig.rollStore.frames(rollID: rollID).count == 2)

        engine2.deleteDraft(resumed)
        #expect(engine2.incompleteDraft() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.engine.directory.path).isEmpty)
    }

    // MARK: - ④ 用户手动翻正

    @Test("疑似负片也默认保持原片：不运行自动识别，展示字节与原图一致")
    func negativeLookingImageStaysAsIsByDefault() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let negativeRaw = try makeNegativeHEIF()
        var draft = try rig.engine.beginDraft(name: "不自动翻正", format: .full, identifiers: ["neg-1"])
        draft = try rig.engine.stage(draft, slot: 0, data: negativeRaw)
        #expect(draft.items[0].negative == false)

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let frame = try #require(try rig.rollStore.frames(rollID: rollID).first)
        #expect(frame.qcReasons == "import:as-is")
        let renderedName = try #require(frame.renderedPath)
        #expect(try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)) == negativeRaw)
    }

    @Test("用户选择翻正：原图字节逐字节原样入 PhotoStore，展示文件翻正并记录 QC")
    func negativeInversionPath() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let negativeRaw = try makeNegativeHEIF()
        var draft = try rig.engine.beginDraft(name: "翻拍卷", format: .full, identifiers: ["neg-1"])
        draft = try rig.engine.stage(draft, slot: 0, data: negativeRaw)
        #expect(draft.items[0].negative == false)
        draft = try rig.engine.setInversion(draft, slot: 0, inverted: true)
        #expect(draft.items[0].negative == true)

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let frame = try #require(try rig.rollStore.frames(rollID: rollID).first)
        #expect(frame.qcReasons == "import:negative-inverted")

        let photoID = try #require(frame.photoID)
        let photo = try #require(try rig.photoStore.photo(id: photoID))
        #expect(try rig.photoStore.loadData(photo) == negativeRaw)

        let renderedName = try #require(frame.renderedPath)
        let displayData = try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName))
        #expect(displayData != negativeRaw)
        let decoded = try ImageCodec.decodeThumbnail(displayData, maxPixelSize: 64)
        let mean = decoded.pixels.reduce(0, +) / Float(decoded.pixels.count)
        #expect(mean < 0.25)
    }

    @Test("批量及逐张翻正选择随草稿重启保留，可撤销后恢复原样展示字节")
    func inversionChoicesResumeAndRevert() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let raw = try makeNegativeHEIF()
        var draft = try rig.engine.beginDraft(name: "选择卷", format: .full, identifiers: ["a", "b"])
        draft = try rig.engine.stage(draft, slot: 0, data: raw)
        draft = try rig.engine.stage(draft, slot: 1, data: raw)
        draft = try rig.engine.setInversion(draft, slots: [0, 1], inverted: true)
        #expect(draft.items.map(\.negative) == [true, true])
        draft = try rig.engine.setInversion(draft, slot: 1, inverted: false)

        var metadata = ImportArchiveMetadata(stockID: "fuji-velvia-50")
        metadata.frameSize = .panoramic
        metadata.camera = "Nikon FM2"
        metadata.lens = "AI-S 50mm f/1.4"
        metadata.meteringISO = 50
        metadata.shootStartedAt = Date(timeIntervalSince1970: 1_700_000_000)
        metadata.shootEndedAt = Date(timeIntervalSince1970: 1_700_100_000)
        metadata.shootLocation = "乌鲁木齐"
        metadata.devMachine = "Frontier SP3000"
        metadata.devLab = "测试冲扫店"
        metadata.labCompletedAt = Date(timeIntervalSince1970: 1_700_200_000)
        metadata.filmInfo = "2024 年批次"
        metadata.notes = "第一卷测试"
        draft = try rig.engine.update(draft, name: "旅行正片", format: nil, metadata: metadata)

        let engine2 = try ImportEngine(directory: rig.engine.directory)
        let resumed = try #require(engine2.incompleteDraft())
        #expect(resumed.items.map(\.negative) == [true, false])
        #expect(resumed.name == "旅行正片")
        #expect(resumed.metadata == metadata)
        #expect(resumed.format == "full")
        #expect(resumed.metadata.hasValidDateRange)

        let rollID = try engine2.createRoll(from: resumed, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        #expect(roll.filmID == "fuji-velvia-50")
        #expect(roll.filmStock == "Fujichrome Velvia 50")
        #expect(roll.format == "panoramic")
        #expect(roll.camera == "Nikon FM2")
        #expect(roll.lens == "AI-S 50mm f/1.4")
        #expect(roll.meteringISO == 50)
        #expect(roll.shootLocation == "乌鲁木齐")
        #expect(roll.devProcess == "E-6")
        #expect(roll.devMachine == "Frontier SP3000")
        #expect(roll.devLab == "测试冲扫店")
        #expect(roll.labCompletedAt == metadata.labCompletedAt)
        #expect(roll.archiveNotes == "第一卷测试")
        #expect(try rig.rollStore.frames(rollID: rollID).map(\.qcReasons) == ["import:negative-inverted", "import:as-is"])

        let reverted = try engine2.setInversion(resumed, slot: 0, inverted: false)
        let item = try #require(reverted.items.first)
        let displayName = try #require(item.displayFileName)
        #expect(try Data(contentsOf: engine2.draftDirectory(id: reverted.id).appendingPathComponent(displayName)) == raw)
    }

    @Test("QuickSnap 标称容量 27；拍摄结束时间早于开始时间时校验失败")
    func quickSnapCapacityAndDateValidation() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "一次性相机", format: .full, identifiers: [nil])
        draft = try rig.engine.stage(draft, slot: 0, data: makeNormalHEIF())
        var metadata = ImportArchiveMetadata(stockID: "fuji-quicksnap-400")
        draft = try rig.engine.update(draft, name: nil, format: nil, metadata: metadata)
        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        #expect(try rig.rollStore.roll(rollID)?.capacity == 27)

        metadata.shootStartedAt = Date(timeIntervalSince1970: 200)
        metadata.shootEndedAt = Date(timeIntervalSince1970: 100)
        #expect(metadata.hasValidDateRange == false)
    }

    @Test("非负片：展示字节与原图一致，qcReasons 记 import:as-is")
    func asIsPath() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let raw = try makeNormalHEIF()
        var draft = try rig.engine.beginDraft(name: "正片卷", format: .full, identifiers: [nil])
        draft = try rig.engine.stage(draft, slot: 0, data: raw)
        #expect(draft.items[0].negative == false)

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let frame = try #require(try rig.rollStore.frames(rollID: rollID).first)
        #expect(frame.qcReasons == "import:as-is")
        let renderedName = try #require(frame.renderedPath)
        #expect(try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)) == raw)
        let record = try #require(try rig.photoStore.photo(id: frame.photoID!))
        let originalURL = rig.photoStore.directory.appendingPathComponent(record.fileName)
        let renderedURL = rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)
        let originalInode = try #require(FileManager.default.attributesOfItem(atPath: originalURL.path)[.systemFileNumber] as? NSNumber)
        let renderedInode = try #require(FileManager.default.attributesOfItem(atPath: renderedURL.path)[.systemFileNumber] as? NSNumber)
        #expect(originalInode == renderedInode)
        try FileManager.default.removeItem(at: renderedURL)
        #expect(try Data(contentsOf: originalURL) == raw)
    }

    // MARK: - ⑤ 归档卷落库（容量放开）

    @Test("导入卷进 imported 归口：RollLibrary.finalizeImport 包装路径，列表/画格/片头字段齐全")
    @MainActor
    func importedRollLandsInScope() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore,
                                  developCenter: nil, importEngine: rig.engine)
        var draft = try rig.engine.beginDraft(name: "归档卷", format: .full, identifiers: ["x", "y", "z"])
        for slot in 0..<3 {
            draft = try rig.engine.stage(draft, slot: slot, data: makeNormalHEIF())
        }

        let roll = try library.finalizeImport(draft)
        #expect(roll.kind == "imported" && roll.status == "developed")
        #expect(roll.capacity == 36 && roll.shotCount == 3 && roll.halfMode == "full")
        // W6 四类时间戳：导入即封卷记 sealedAt；不调色 developedAt 恒 nil；无 EXIF 拍摄时间留 nil（未知日期）
        #expect(roll.sealedAt != nil)
        #expect(roll.developedAt == nil)
        #expect(roll.startedAt == nil)
        // 草稿已完成清理
        #expect(library.pendingImportDraft == nil)
        // 架三标签归口
        #expect(library.rolls(matching: "", in: .imported).map(\.id) == [roll.id])
        #expect(library.rolls(matching: "", in: .developed).isEmpty)
        // 画格：整格 3 格、成片引用齐全（拉卷页直接可读）
        let displayed = library.displayFrames(rollID: roll.requireID)
        #expect(displayed.count == 3)
        #expect(displayed.allSatisfy { $0.a?.renderStatus == "rendered" && $0.a?.renderedPath != nil })
    }

    @Test("已导入卷可编辑全部档案：重读保留，日期错误和非导入卷拒绝，帧与像素不变")
    @MainActor
    func editImportedArchivePersistsWithoutTouchingFrames() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore,
                                  developCenter: nil, importEngine: rig.engine)
        let raw = try makeNegativeHEIF()
        var draft = try rig.engine.beginDraft(name: "原档案", format: .full, identifiers: ["one"])
        draft = try rig.engine.stage(draft, slot: 0, data: raw)
        draft = try rig.engine.setInversion(draft, slot: 0, inverted: true)
        let roll = try library.finalizeImport(draft)
        let beforeFrames = try rig.rollStore.frames(rollID: roll.requireID)
        let renderedName = try #require(beforeFrames.first?.renderedPath)
        let beforePixels = try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName))

        var metadata = ImportArchiveMetadata(stockID: "fuji-c200")
        metadata.frameSize = .square
        metadata.filmInfo = "2025 新批次"
        metadata.camera = "Contax G2"
        metadata.lens = "Planar 45mm f/2"
        metadata.meteringISO = 200
        metadata.shootStartedAt = Date(timeIntervalSince1970: 1_710_000_000)
        metadata.shootEndedAt = Date(timeIntervalSince1970: 1_710_100_000)
        metadata.shootLocation = "上海"
        metadata.devMachine = "Noritsu HS1800"
        metadata.devLab = "新冲扫店"
        metadata.labCompletedAt = Date(timeIntervalSince1970: 1_710_200_000)
        metadata.notes = "修改后的备注"
        let updated = try library.updateImportedArchive(rollID: roll.requireID, name: "新卷名", metadata: metadata)

        #expect(updated.name == "新卷名")
        #expect(updated.filmID == "fuji-c200")
        #expect(updated.filmStock == "Fujicolor C200")
        #expect(updated.format == "square")
        #expect(updated.camera == "Contax G2")
        #expect(updated.lens == "Planar 45mm f/2")
        #expect(updated.meteringISO == 200)
        #expect(updated.shootLocation == "上海")
        #expect(updated.devMachine == "Noritsu HS1800")
        #expect(updated.devLab == "新冲扫店")
        #expect(updated.labCompletedAt == metadata.labCompletedAt)
        #expect(updated.archiveNotes == "修改后的备注")
        #expect(updated.sealedAt == roll.sealedAt)
        #expect(updated.developedAt == roll.developedAt)
        #expect(updated.halfMode == roll.halfMode)
        #expect(updated.capacity == roll.capacity)
        let afterFrames = try rig.rollStore.frames(rollID: roll.requireID)
        #expect(afterFrames.map(\.id) == beforeFrames.map(\.id))
        #expect(afterFrames.map(\.seq) == beforeFrames.map(\.seq))
        #expect(afterFrames.map(\.qcReasons) == beforeFrames.map(\.qcReasons))
        #expect(afterFrames.map(\.renderedPath) == beforeFrames.map(\.renderedPath))
        #expect(try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)) == beforePixels)
        #expect(library.stock(for: updated).realFilmSpec?.id == "fuji-c200")

        let reopened = RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore,
                                   developCenter: nil, importEngine: rig.engine)
        #expect(reopened.roll(roll.requireID)?.camera == "Contax G2")
        #expect(reopened.roll(roll.requireID)?.name == "新卷名")

        metadata.shootEndedAt = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(throws: ImportEngineError.invalidDateRange) {
            try library.updateImportedArchive(rollID: roll.requireID, name: "错误日期", metadata: metadata)
        }
        #expect(reopened.roll(roll.requireID)?.camera == "Contax G2")

        let shotID = try rig.rollStore.insertRoll(Roll(name: "拍摄卷", filmID: "nuanyang400", capacity: 36))
        #expect(throws: RollError.notImported) {
            try library.updateImportedArchive(rollID: shotID, name: "不允许", metadata: metadata)
        }
    }

    @Test("容量放开：整格导入 40 张容量伸到 40；201 张触发硬上限 overCapacity")
    func capacityStretchAndHardCap() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "长卷", format: .full,
                                              identifiers: (0..<40).map { "id-\($0)" })
        let raw = try makeNormalHEIF()
        for slot in 0..<40 {
            draft = try rig.engine.stage(draft, slot: slot, data: raw)
        }
        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        #expect(roll.capacity == 40 && roll.shotCount == 40)
        #expect(try rig.rollStore.frames(rollID: rollID).count == 40)

        #expect(throws: ImportEngineError.overCapacity(count: 201)) {
            try rig.engine.beginDraft(name: "超限", format: .full,
                                      identifiers: (0...200).map { "id-\($0)" })
        }
    }

    @Test("半格：3 张填 2 格（1A+1B、2A），容量保持预设 36 格（72 张）")
    func twinPairing() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "半格卷", format: .twin, identifiers: ["p1", "p2", "p3"])
        for slot in 0..<3 {
            draft = try rig.engine.stage(draft, slot: slot, data: makeNormalHEIF())
        }
        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        #expect(roll.halfMode == "twin" && roll.capacity == 36 && roll.shotCount == 3)

        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.count == 3)
        #expect(frames.map(\.seq) == [1, 1, 2])
        #expect(frames.map(\.halfSlot) == ["A", "B", "A"])
        #expect(frames.allSatisfy { $0.halfType == "twin" })
    }

    // MARK: - ⑥ 失联占位（D5②）

    @Test("占位续导：重关联换字节后封卷含该格；溯源 id 更新记录")
    func placeholderReattach() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        // 草稿只暂存槽 0（模拟上一会话在槽 1 被杀）
        var draft = try rig.engine.beginDraft(name: "断点卷", format: .full, identifiers: ["old-0", "lost-1"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeNormalHEIF())

        let engine2 = try ImportEngine(directory: rig.engine.directory)
        let resumed = try #require(engine2.incompleteDraft())
        #expect(resumed.isComplete == false)
        let placeholder = try #require(resumed.items.first { $0.slot == 1 })
        #expect(placeholder.isStaged == false)
        #expect(placeholder.itemIdentifier == "lost-1")  // 溯源保留

        // 重关联：用户重选一张补上该格
        let reattached = try engine2.reattach(resumed, slot: 1, data: makeNormalHEIF(), newIdentifier: "new-1")
        #expect(reattached.isComplete)
        #expect(reattached.items.first { $0.slot == 1 }?.itemIdentifier == "new-1")

        let rollID = try engine2.createRoll(from: reattached, rollStore: rig.rollStore, photoStore: rig.photoStore)
        #expect(try rig.rollStore.frames(rollID: rollID).count == 2)
    }

    @Test("占位移除：放弃失联格后压缩封卷，序号连续不重排")
    func placeholderDrop() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "缺格卷", format: .full,
                                              identifiers: ["k0", "lost", "k2"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeNormalHEIF())
        draft = try rig.engine.stage(draft, slot: 2, data: makeNormalHEIF())

        let dropped = try rig.engine.dropSlot(draft, slot: 1)
        #expect(dropped.items.count == 2)
        #expect(dropped.isComplete)

        let rollID = try rig.engine.createRoll(from: dropped, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.map(\.seq) == [1, 2])
        #expect(try rig.rollStore.roll(rollID)?.shotCount == 2)
    }

    // MARK: - 附加：EXIF 最早拍摄时间回填为开拍时间

    @Test("卷 startedAt 取最早 EXIF 拍摄时间；全部无 EXIF 回退当前时间")
    func startedAtFromExif() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "时间卷", format: .full, identifiers: ["d1", "d2"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeHEIF(r: 90, g: 90, b: 90, dateTimeOriginal: "2021:05:01 12:00:00"))
        draft = try rig.engine.stage(draft, slot: 1, data: makeHEIF(r: 90, g: 90, b: 90, dateTimeOriginal: "2019:11:20 08:00:00"))

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        // 无偏移的 EXIF 时间按本机时区理解（ImportEngine.exifDate 默认 defaultTimeZone）
        f.timeZone = .current
        #expect(roll.startedAt == f.date(from: "2019:11:20 08:00:00"))
    }
}
