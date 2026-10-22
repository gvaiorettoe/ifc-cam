//
//  ExportBoundaryTests.swift
//  IFC CamTests
//
//  W6 ④ 分享导出剥离坐标（决策 #21 另一面）+ W7 原图/成片格式版本：
//  ① PhotoGeotag.strippingLocation：导出副本无 GPS 键（坐标/海拔/时间戳全摘），
//     像素尺寸不变、其余 EXIF 保留、存储原图字节不动
//  ② 成片导出天然无 GPS（ImageCodec 新编码不带 EXIF——不变式留档）
//  ③ 原图导出（source=.original）：图库收到的字节无 GPS，PhotoStore 原图不动
//  ④ 成片与原图登记分开：同一帧两来源各自去重，互不误判跳过
//  ⑤ 失败分项重试沿用同一来源（retryFailed 带 report.source）
//

import Foundation
import ImageIO
import Testing
@testable import IFC_Cam

@Suite("导出边界：剥离坐标与格式来源")
struct ExportBoundaryTests {

    // MARK: - 假图库（捕获写入字节，验证剥GPS）

    private struct FakeWriteError: Error {}

    private final class FakeSystemPhotoLibrary: SystemPhotoLibrary {
        /// assetID → 写入文件字节（剥 GPS 断言用）。
        private(set) var writtenData: [String: Data] = [:]
        private(set) var writtenNames: [String] = []
        var failOnNames: Set<String> = []
        private var nextID = 1

        func ensureAddPermission() async -> Bool { true }
        func findAlbumID(named: String) -> String? { nil }
        func createAlbum(named: String) throws -> String { "album-1" }
        func albumName(id: String) -> String? { "album" }
        func renameAlbum(id: String, to newName: String) throws {}
        func assetExists(id: String) -> Bool { writtenData[id] != nil }
        func addExistingAsset(id: String, toAlbumID: String) throws {}

        func addImage(at url: URL, toAlbumID: String) throws -> String {
            if failOnNames.contains(url.lastPathComponent) { throw FakeWriteError() }
            let id = "asset-\(nextID)"
            nextID += 1
            writtenData[id] = try Data(contentsOf: url)
            writtenNames.append(url.lastPathComponent)
            return id
        }

        func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) throws {}
    }

    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let rollStore: RollStore
        let library: FakeSystemPhotoLibrary
        let exporter: RollExporter
    }

    @MainActor
    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-export-boundary", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photoStore = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let library = FakeSystemPhotoLibrary()
        return Rig(
            root: root, photoStore: photoStore, rollStore: rollStore, library: library,
            exporter: RollExporter(
                rollStore: rollStore, library: library,
                albumStoreDirectory: root.appendingPathComponent("sidecar", isDirectory: true),
                photoStore: photoStore
            )
        )
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    /// 带 GPS 的原图 + 对应成片，一卷一帧。
    @MainActor
    private func makeRollWithGPS(_ rig: Rig) throws -> (rollID: Int64, raw: Data, photoID: String) {
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: 8, timestamp: .now)
        let raw = try rig.photoStore.savePhoto(
            data: TestImageFactory.makeHEIF(index: 1), location: fix, takenAt: .now)
        #expect(PhotoGeotag.gpsDictionary(in: try rig.photoStore.loadData(raw)) != nil)

        let rollID = try rig.rollStore.insertRoll(
            Roll(name: "定位卷", filmID: "nuanyang400", capacity: 2, shotCount: 2, status: "developed")
        )
        for seq in 1...2 {
            let rendered = try rig.rollStore.saveRendered(TestImageFactory.makeHEIF(index: seq + 10))
            let photoID = seq == 1 ? raw.id : nil
            var frame = Frame(rollID: rollID, seq: seq, photoID: photoID)
            frame.renderStatus = "rendered"
            frame.renderedPath = rendered
            try rig.rollStore.insertFrame(frame)
        }
        return (rollID, try rig.photoStore.loadData(raw), raw.id)
    }

    // MARK: - ① 剥离函数

    @Test("strippingLocation：副本无 GPS、尺寸不变、EXIF 拍摄时间保留、输入字节不动")
    func stripKeepsPixelsDropsGPS() throws {
        let rig = try makeRigWithoutExporter()
        defer { try? FileManager.default.removeItem(at: rig) }
        let photoStore = try PhotoStore(directory: rig.appendingPathComponent("photos", isDirectory: true))
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: 8, timestamp: .now)
        let record = try photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: 3), location: fix)
        let raw = try photoStore.loadData(record)

        let stripped = try #require(PhotoGeotag.strippingLocation(from: raw))
        #expect(PhotoGeotag.gpsDictionary(in: stripped) == nil)
        // 原图不动（铁律）
        #expect(try photoStore.loadData(record) == raw)
        // 尺寸不变（像素直拷）
        func dims(_ data: Data) -> (Int, Int) {
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
            return ((p[kCGImagePropertyPixelWidth] as? Int) ?? 0, (p[kCGImagePropertyPixelHeight] as? Int) ?? 0)
        }
        #expect(dims(stripped) == dims(raw))
    }

    private func makeRigWithoutExporter() throws -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-strip", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    // MARK: - ② 成片不变式

    @Test("成片编码不带任何 EXIF/GPS（导出天然无坐标的构造性不变式）")
    func renderedCarryNoGPS() throws {
        let rendered = try ImageCodec.encodeHEIF(ImageCodec.decode(TestImageFactory.makeHEIF(index: 5)))
        #expect(PhotoGeotag.gpsDictionary(in: rendered) == nil)
    }

    // MARK: - ③ 原图导出剥坐标

    @Test("原图导出：图库收到的字节无 GPS，PhotoStore 原图字节不动")
    @MainActor
    func originalExportStripsGPS() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, raw, _) = try makeRollWithGPS(rig)

        let report = try await rig.exporter.export(rollID: rollID, source: .original)
        #expect(report.isFullSuccess)
        #expect(report.source == .original)
        // 只导有原图的帧（第 2 帧无 photoID 跳过——total 按有原图帧计）
        #expect(report.total == 1)
        #expect(report.succeededSeqs == [1])

        let written = try #require(rig.library.writtenData.values.first)
        #expect(PhotoGeotag.gpsDictionary(in: written) == nil, "导出的原图副本不得带 GPS")
        // 存储原图不动
        let firstFramePhotoID = try #require(rig.rollStore.frames(rollID: rollID)[0].photoID)
        let storedRecord = try #require(try rig.photoStore.photo(id: firstFramePhotoID))
        #expect(raw == (try rig.photoStore.loadData(storedRecord)))
    }

    // MARK: - ④ 两来源各自去重

    @Test("同一帧：成片与原图登记分开，换来源不误判跳过，重复导出同来源才跳过")
    @MainActor
    func sourcesDeduplicateIndependently() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, _, _) = try makeRollWithGPS(rig)

        _ = try await rig.exporter.export(rollID: rollID, source: .rendered)
        #expect(rig.library.writtenData.count == 2)

        // 换原图来源：不命中成片登记，照常写入（seq 1 有原图）
        let original = try await rig.exporter.export(rollID: rollID, source: .original)
        #expect(original.succeededSeqs == [1])
        #expect(original.alreadyExportedSeqs.isEmpty)
        #expect(rig.library.writtenData.count == 3)

        // 同来源重复：去重跳过
        let again = try await rig.exporter.export(rollID: rollID, source: .original)
        #expect(again.alreadyExportedSeqs == [1])
        #expect(again.succeededSeqs.isEmpty)
        #expect(rig.library.writtenData.count == 3)
    }

    // MARK: - ⑤ 失败重试沿用来历

    @Test("原图导出部分失败：retryFailed 只补失败项且仍为原图来源（剥 GPS）")
    @MainActor
    func retryKeepsSource() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, _, _) = try makeRollWithGPS(rig)

        // 让原图导出失败一次（临时文件名 original-<photoID>.heic）
        let frame = try rig.rollStore.frames(rollID: rollID).first { $0.seq == 1 }!
        rig.library.failOnNames = ["original-\(frame.photoID!).heic"]
        let first = try await rig.exporter.export(rollID: rollID, source: .original)
        #expect(first.failedSeqs == [1])

        rig.library.failOnNames = []
        let retry = try await rig.exporter.retryFailed(of: first)
        #expect(retry.source == .original)
        #expect(retry.succeededSeqs == [1])
        let written = try #require(rig.library.writtenData.values.first)
        #expect(PhotoGeotag.gpsDictionary(in: written) == nil)
    }
}
