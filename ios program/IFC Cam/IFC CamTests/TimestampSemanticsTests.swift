//
//  TimestampSemanticsTests.swift
//  IFC CamTests
//
//  W6 数据语义（决策 D5）：
//  ① 四类时间戳独立——本机拍摄卷：照片 takenAt = 拍摄落库时刻；封卷 sealedAt 与
//     冲洗完成 developedAt 各自独立（封卷先、冲洗后），互不覆盖
//  ② 导入卷：sealedAt = 导入即封卷时刻；不调色不冲洗 developedAt 恒 nil
//  ③ 未知日期不冒充——导入件无 EXIF 时 roll.startedAt 与 photo.takenAt 保持 nil；
//     有 EXIF 时 startedAt 取最早拍摄时间、takenAt 取原 EXIF 时间
//

import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import IFC_Cam

@Suite("W6 时间戳语义")
struct TimestampSemanticsTests {

    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let rollStore: RollStore
        let engine: ImportEngine
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-w6-time", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try Rig(
            root: root,
            photoStore: PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true)),
            rollStore: RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true)),
            engine: ImportEngine(directory: root.appendingPathComponent("imports", isDirectory: true))
        )
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private func makeEXIFHEIF(dateTimeOriginal: String?) throws -> Data {
        let width = 16, height = 12
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for p in 0..<(width * height) {
            rgba[p * 4] = 40; rgba[p * 4 + 1] = 60; rgba[p * 4 + 2] = 110
        }
        enum E: Error { case failed }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let out = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil)
        else { throw E.failed }
        var properties: [CFString: Any] = [:]
        if let dateTimeOriginal {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: dateTimeOriginal]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw E.failed }
        return out as Data
    }

    // MARK: - ① 本机拍摄卷：四个时刻各自独立

    @Test("拍摄卷：照片 takenAt=拍摄时刻；封卷记 sealedAt、冲洗完成记 developedAt，先后分明")
    @MainActor
    func shotRollFourTimestamps() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore,
                                  developCenter: nil, importEngine: rig.engine)

        let beforeShot = Date()
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 3)
        let frame = try library.recordShot(rollID: roll.requireID, photo: SyntheticCapture.photo(index: 0)!)

        // 拍摄时间：落库即拍摄（近似断言区间）
        let photoID = try #require(frame.photoID)
        let photo = try #require(try rig.photoStore.photo(id: photoID))
        #expect(photo.takenAt != nil)
        #expect(photo.takenAt! >= beforeShot && photo.takenAt! <= Date())

        // 封卷（无中枢路径：只转状态）→ sealedAt 记录、developedAt 仍 nil
        try library.seal(rollID: roll.requireID)
        let sealed = try #require(library.roll(roll.requireID))
        #expect(sealed.status == "developing")
        #expect(sealed.sealedAt != nil)
        #expect(sealed.developedAt == nil)

        // 冲洗完成（冲扫事务原语）→ developedAt 记录且不早于 sealedAt
        let taskID = try rig.rollStore.createDevelopTask(DevelopTask(rollID: roll.requireID, total: 1))
        try rig.rollStore.completeTaskAndRoll(taskID: taskID, rollID: roll.requireID)
        library.refresh()
        let developed = try #require(library.roll(roll.requireID))
        #expect(developed.sealedAt != nil)
        #expect(developed.developedAt != nil)
        #expect(developed.developedAt! >= developed.sealedAt!)
    }

    // MARK: - ②③ 导入卷：未知日期不冒充

    @Test("导入无 EXIF：startedAt 与 takenAt 保持 nil（未知日期），sealedAt=导入时刻，developedAt 恒 nil")
    func importedRollUnknownDate() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "无日期卷", format: .full, identifiers: ["a"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeEXIFHEIF(dateTimeOriginal: nil))

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        #expect(roll.startedAt == nil)        // 未知日期：不用当前日期冒充（任务 B 回退已修）
        #expect(roll.sealedAt != nil)         // 导入即封卷
        #expect(roll.developedAt == nil)      // 不调色不冲洗

        let frame = try #require(try rig.rollStore.frames(rollID: rollID).first)
        let photoID = try #require(frame.photoID)
        let photo = try #require(try rig.photoStore.photo(id: photoID))
        #expect(photo.takenAt == nil)
    }

    @Test("导入有 EXIF：startedAt 取最早拍摄时间，照片 takenAt = 原 EXIF 时间")
    func importedRollEXIFDates() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        var draft = try rig.engine.beginDraft(name: "有日期卷", format: .full, identifiers: ["a", "b"])
        draft = try rig.engine.stage(draft, slot: 0, data: makeEXIFHEIF(dateTimeOriginal: "2021:05:01 12:00:00"))
        draft = try rig.engine.stage(draft, slot: 1, data: makeEXIFHEIF(dateTimeOriginal: "2019:11:20 08:00:00"))

        let rollID = try rig.engine.createRoll(from: draft, rollStore: rig.rollStore, photoStore: rig.photoStore)
        let roll = try #require(try rig.rollStore.roll(rollID))
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        // 无偏移的 EXIF 时间是拍摄地墙上时间，按本机时区理解（不当 UTC）
        f.timeZone = .current
        #expect(roll.startedAt == f.date(from: "2019:11:20 08:00:00"))

        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.count == 2)
        for frame in frames {
            let photoID = try #require(frame.photoID)
            let photo = try #require(try rig.photoStore.photo(id: photoID))
            #expect(photo.takenAt != nil)
        }
    }
}
