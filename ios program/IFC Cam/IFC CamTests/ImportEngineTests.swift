//
//  ImportEngineTests.swift
//  IFC CamTests
//
//  W5 导入增强（决策 D4/D5②/D9）：
//  ① 排序：EXIF 拍摄时间升序 → itemIdentifier 字典序 → 选择序号，三级全确定性
//  ② 可读后封卷：坏图指名拦截、占位未处理拦截，卷不建半成品
//  ③ 草稿暂存：清单+暂存文件落盘，新实例（模拟杀进程）读回并续导封卷，完成清理
//  ④ 负片翻拍自动翻正（D4）：命中帧存原图字节原样 + 翻正展示文件，判定记入 qcReasons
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
    private func makeHEIF(r: UInt8, g: UInt8, b: UInt8, dateTimeOriginal: String? = nil) throws -> Data {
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
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: dateTimeOriginal]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.creationFailed }
        return out as Data
    }

    /// 橙色偏亮的合成「负片翻拍件」（片基色，应命中 looksLikeNegative）。
    private func makeNegativeHEIF() throws -> Data {
        try makeHEIF(r: 196, g: 128, b: 60)
    }

    /// 正常照片（暗蓝底，不应命中负片判定）。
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

    // MARK: - ④ 负片翻拍自动翻正（D4）

    @Test("负片命中：原图字节逐字节原样入 PhotoStore，展示文件为翻正正片，qcReasons 记判定")
    func negativeInversionPath() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let negativeRaw = try makeNegativeHEIF()
        var draft = try rig.engine.beginDraft(name: "翻拍卷", format: .full, identifiers: ["neg-1"])
        draft = try rig.engine.stage(draft, slot: 0, data: negativeRaw)
        #expect(draft.items[0].negative == true)

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let frame = try #require(try rig.rollStore.frames(rollID: rollID).first)
        #expect(frame.qcReasons == "import:negative-inverted")

        // 原图字节不动（铁律）
        let photoID = try #require(frame.photoID)
        let photo = try #require(try rig.photoStore.photo(id: photoID))
        #expect(try rig.photoStore.loadData(photo) == negativeRaw)

        // 展示文件存在且已翻正（字节 ≠ 原图；可解码；像素经片基归一化后片基区应近黑场）
        let renderedName = try #require(frame.renderedPath)
        let displayData = try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(renderedName))
        #expect(displayData != negativeRaw)
        let decoded = try ImageCodec.decodeThumbnail(displayData, maxPixelSize: 64)
        let mean = decoded.pixels.reduce(0, +) / Float(decoded.pixels.count)
        #expect(mean < 0.25)  // 全片基负片翻正后近全黑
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
        f.timeZone = TimeZone(identifier: "UTC")
        #expect(roll.startedAt == f.date(from: "2019:11:20 08:00:00"))
    }
}
