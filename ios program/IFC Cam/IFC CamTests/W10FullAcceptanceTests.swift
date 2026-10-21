import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import IFC_Cam

@Suite("W10-full 其余验收")
struct W10FullAcceptanceTests {
    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let rollStore: RollStore
    }

    private enum FactoryError: Error {
        case creationFailed
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-w10-full", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try Rig(
            root: root,
            photoStore: PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true)),
            rollStore: RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        )
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private func gradient(width: Int = 8, height: Int = 6) -> FloatImage {
        var pixels = [Float](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let base = (y * width + x) * 3
                pixels[base] = Float(x) / Float(max(width - 1, 1))
                pixels[base + 1] = Float(y) / Float(max(height - 1, 1))
                pixels[base + 2] = 0.25
            }
        }
        return FloatImage(width: width, height: height, pixels: pixels)
    }

    private func solid(width: Int = 16, height: Int = 12, r: Float, g: Float, b: Float) -> FloatImage {
        var pixels = [Float](repeating: 0, count: width * height * 3)
        for index in stride(from: 0, to: pixels.count, by: 3) {
            pixels[index] = r
            pixels[index + 1] = g
            pixels[index + 2] = b
        }
        return FloatImage(width: width, height: height, pixels: pixels)
    }

    private func makeHEIF(_ image: FloatImage, orientation: Int = 1) throws -> Data {
        let rgb = image.quantizedRGB8()
        var rgba = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for pixel in 0..<(image.width * image.height) {
            rgba[pixel * 4] = rgb[pixel * 3]
            rgba[pixel * 4 + 1] = rgb[pixel * 3 + 1]
            rgba[pixel * 4 + 2] = rgb[pixel * 3 + 2]
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = CGImage(
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                output, UTType.heic.identifier as CFString, 1, nil)
        else { throw FactoryError.creationFailed }
        let properties = [kCGImagePropertyOrientation as String: orientation] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.creationFailed }
        return output as Data
    }

    private final class FakeLibrary: SystemPhotoLibrary, @unchecked Sendable {
        private(set) var images: [String] = []
        private(set) var createAlbumCalls = 0
        private var name: String?

        func ensureAddPermission() async -> Bool { true }
        func findAlbumID(named: String) -> String? { name == named ? "w10-album" : nil }
        func createAlbum(named: String) throws -> String {
            createAlbumCalls += 1
            name = named
            return "w10-album"
        }
        func albumName(id: String) -> String? { name }
        func renameAlbum(id: String, to newName: String) throws { name = newName }
        func addImage(at url: URL, toAlbumID: String) throws -> String {
            _ = try Data(contentsOf: url)
            images.append(url.lastPathComponent)
            return "w10-asset-\(images.count)"
        }
        func assetExists(id: String) -> Bool { false }
        func addExistingAsset(id: String, toAlbumID: String) throws {}
        func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) throws {
            images.append(photoURL.lastPathComponent)
        }
    }

    @Test("只拍半格 A 即封卷：A/旁注/画格冻结，B 留白", arguments: [false, true])
    @MainActor
    func loneASealFreezesMockFrames(advanceToB: Bool) throws {
        let store = MockRollStore(autoCompleteDevelop: false)
        let roll = store.loadFilm(.nuanyang400, format: .twin, capacity: 3)
        let photoA = try roll.shoot()
        try roll.setNote(seq: 1, text: "只拍 A 的旁注")
        if advanceToB {
            try roll.advance()
            #expect(roll.currentSlot == .b)
        }

        store.develop(roll)
        let frozenFrames = roll.frames
        #expect(roll.status == .developing)
        #expect(roll.sealedAt != nil)
        #expect(roll.blankHalfCount == 1)
        #expect(roll.frames[0].photoA == photoA)
        #expect(roll.frames[0].photoB == nil)
        #expect(roll.frames[0].note == "只拍 A 的旁注")
        #expect(throws: RollError.sealed) { try roll.shoot() }
        #expect(throws: RollError.sealed) { try roll.advance() }
        #expect(throws: RollError.sealed) { try roll.setFormat(.full) }
        #expect(throws: RollError.sealed) { try roll.setNote(seq: 1, text: "改原注") }
        #expect(roll.frames == frozenFrames)

        store.completeDeveloping(roll)
        store.develop(roll)
        #expect(roll.status == .developed)
        #expect(roll.frames == frozenFrames)
        #expect(store.activeRoll == nil)
    }

    @Test("单独 A 持久化冲扫：不造 B 帧/重复任务/幽灵文件，导出可读")
    @MainActor
    func loneAPersistentDevelopAndExport() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let raw = try makeHEIF(gradient())
        let photo = try rig.photoStore.savePhoto(data: raw, orientation: 1, width: 8, height: 6)
        var initialRoll = Roll(
            name: "单独A验证卷", filmID: "nuanyang400", capacity: 3, shotCount: 1, halfMode: "twin")
        initialRoll.pendingAdvance = 1
        let rollID = try rig.rollStore.insertRoll(initialRoll)
        try rig.rollStore.insertFrame(Frame(
            rollID: rollID, seq: 1, photoID: photo.id, halfType: "twin", halfSlot: "A"))
        let runner = DevelopRunner(
            rollStore: rig.rollStore, photoStore: rig.photoStore, processor: DevelopRunner.liveProcessor())

        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        #expect(try runner.enqueueDevelop(rollID: rollID) == taskID)
        try await runner.pump()

        let task = try #require(try rig.rollStore.developTask(taskID))
        #expect(task.status == "done" && task.total == 1 && task.doneCount == 1 && task.failedCount == 0)
        #expect(try rig.rollStore.roll(rollID)?.status == "developed")
        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.count == 1)
        #expect(frames[0].halfSlot == "A" && frames[0].photoID == photo.id)
        #expect(frames[0].renderStatus == "rendered")
        #expect(try rig.photoStore.loadData(photo) == raw)

        let renderedName = try #require(frames[0].renderedPath)
        let renderedURL = rig.rollStore.renderedDirectory.appendingPathComponent(renderedName)
        let renderedData = try Data(contentsOf: renderedURL)
        let decoded = try ImageCodec.decode(renderedData)
        #expect(decoded.width == 8 && decoded.height == 6)

        #expect(try runner.enqueueDevelop(rollID: rollID) == nil)
        try await runner.pump()
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.rollStore.renderedDirectory.path) == [renderedName])
        let recovery = try rig.rollStore.recover()
        #expect(recovery.removedTmp == 0 && recovery.orphanRenders == 0 && recovery.resetFrames == 0)

        let library = FakeLibrary()
        let exporter = RollExporter(
            rollStore: rig.rollStore, library: library, albumStoreDirectory: rig.root)
        let report = try await exporter.export(rollID: rollID)
        #expect(report.isFullSuccess && report.total == 1 && report.succeededSeqs == [1])
        #expect(library.images == [renderedName])
        #expect(library.createAlbumCalls == 1)
    }

    @Test("同卷 A/B 竖横混拍：成片应用 EXIF 方向，长文封卷后原样保留")
    func mixedOrientationAndLongNote() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let landscapeRaw = try makeHEIF(gradient(), orientation: 1)
        let portraitRaw = try makeHEIF(gradient(), orientation: 6)
        let landscape = try rig.photoStore.savePhoto(
            data: landscapeRaw, orientation: 1, width: 8, height: 6)
        let portrait = try rig.photoStore.savePhoto(
            data: portraitRaw, orientation: 6, width: 8, height: 6)
        let rollID = try rig.rollStore.insertRoll(Roll(
            name: "竖横混拍长文卷", filmID: "nuanyang400", capacity: 1, shotCount: 2, halfMode: "twin"))
        let frameAID = try rig.rollStore.insertFrame(Frame(
            rollID: rollID, seq: 1, photoID: landscape.id, halfType: "twin", halfSlot: "A"))
        try rig.rollStore.insertFrame(Frame(
            rollID: rollID, seq: 1, photoID: portrait.id, halfType: "twin", halfSlot: "B"))
        let longText = String(repeating: "海边长文🌊：保留原始比例，不裁切、不拉伸。", count: 80)
            + "\nEnglish / 日本語 / 한국어\n" + String(repeating: "末段仍须完整可读。", count: 40)
        try rig.rollStore.writeNote(frameID: frameAID, text: longText)
        let runner = DevelopRunner(
            rollStore: rig.rollStore, photoStore: rig.photoStore, processor: DevelopRunner.liveProcessor())
        _ = try #require(try runner.enqueueDevelop(rollID: rollID))
        try await runner.pump()

        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.count == 2)
        #expect(frames.allSatisfy { $0.renderStatus == "rendered" })
        let frameA = try #require(frames.first { $0.halfSlot == "A" })
        let frameB = try #require(frames.first { $0.halfSlot == "B" })
        #expect(frameA.note == longText && frameA.noteStatus == "written")
        #expect(frameB.note == nil)
        #expect(try rig.photoStore.loadData(landscape) == landscapeRaw)
        #expect(try rig.photoStore.loadData(portrait) == portraitRaw)

        let outputA = try ImageCodec.decode(Data(contentsOf: rig.rollStore.renderedDirectory
            .appendingPathComponent(try #require(frameA.renderedPath))))
        let outputB = try ImageCodec.decode(Data(contentsOf: rig.rollStore.renderedDirectory
            .appendingPathComponent(try #require(frameB.renderedPath))))
        let orientedReference = try ImageCodec.decodeThumbnail(portraitRaw, maxPixelSize: 64)
        #expect(outputA.width == 8 && outputA.height == 6)
        #expect(orientedReference.width == 6 && orientedReference.height == 8)
        #expect(outputB.width == orientedReference.width && outputB.height == orientedReference.height,
                "EXIF orientation=6 的全分辨率成片应为 6×8，实际为 \(outputB.width)×\(outputB.height)")

        let renderedBName = try #require(frameB.renderedPath)
        let renderedBBefore = try Data(contentsOf: rig.rollStore.renderedDirectory
            .appendingPathComponent(renderedBName))
        try rig.rollStore.appendArchiveNote(frameID: frameAID, text: "封卷后的档案补充")
        let updatedA = try #require(try rig.rollStore.frame(frameAID))
        #expect(updatedA.note == longText)
        #expect(updatedA.archiveNote == "封卷后的档案补充")
        #expect(try Data(contentsOf: rig.rollStore.renderedDirectory
            .appendingPathComponent(renderedBName)) == renderedBBefore)
    }

    @Test("重复快门请求不占第二格，不产生第二张占位照片")
    @MainActor
    func duplicateShutterDoesNotConsumeAnotherFrame() {
        let store = MockRollStore(autoCompleteDevelop: false)
        let roll = store.loadFilm(.nuanyang400, format: .twin, capacity: 3)
        let first = store.tapShutter(on: roll, freeAdvance: false)
        let duplicate = store.tapShutter(on: roll, freeAdvance: false)
        #expect(first != nil)
        #expect(duplicate == nil)
        #expect(roll.shotCount == 1)
        #expect(roll.frames.filter { $0.hasPhoto }.count == 1)
        #expect(roll.frames[0].photoA != nil && roll.frames[0].photoB == nil)
    }

    @MainActor
    private final class RevocableLocationProvider: LocationProviding {
        var authorized = true
        var fix: LocationFix?

        var isAuthorizationDenied: Bool { !authorized }

        func requestWhenInUseAuthorization() async -> Bool { authorized }
        func currentLocation() async -> LocationFix? { authorized ? fix : nil }
    }

    @Test("定位授权撤销：新照片不带位置，已存照片与坐标不丢")
    @MainActor
    func locationRevocationKeepsStoredPhotos() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: nil, timestamp: .now)
        let existing = try rig.photoStore.savePhoto(
            data: makeHEIF(gradient()), location: fix)
        let provider = RevocableLocationProvider()
        provider.fix = fix
        let center = LocationCenter(provider: provider, recordLocation: { true })
        await center.prepareForShooting()
        #expect(center.lastFix == fix)
        #expect(center.authorizationDenied == false)

        provider.authorized = false
        await center.prepareForShooting()
        #expect(center.lastFix == nil)
        // 拒绝态发布：拍摄页据此展示中文引导（2026-10-22 接真阻塞项）
        #expect(center.authorizationDenied == true)
        #expect(await center.fixForShot() == nil)
        #expect(try rig.photoStore.count() == 1)
        #expect(try rig.photoStore.photo(id: existing.id)?.latitude == fix.latitude)
        #expect(try rig.photoStore.photo(id: existing.id)?.longitude == fix.longitude)
        let verification = try rig.photoStore.verify()
        #expect(verification.recordsMissingFile.isEmpty && verification.filesMissingRecord.isEmpty)
        #expect(verification.corruptFiles.isEmpty)
    }

    @Test("极亮/极暗/纯色样片走真实持久化冲扫管线，不判损坏且像素有限有界", arguments: filmIDs)
    func extremeSamplesThroughLivePipeline(filmID: String) async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let samples = [
            ("极亮", solid(r: 0.995, g: 0.995, b: 0.995)),
            ("极暗", solid(r: 0.005, g: 0.005, b: 0.005)),
            ("纯色", solid(r: 0.18, g: 0.55, b: 0.82)),
        ]
        let rollID = try rig.rollStore.insertRoll(Roll(
            name: "亮暗纯色验证卷", filmID: filmID, capacity: 3, shotCount: 3))
        for (index, sample) in samples.enumerated() {
            let data = try makeHEIF(sample.1)
            let photo = try rig.photoStore.savePhoto(
                data: data, orientation: 1, width: Int32(sample.1.width), height: Int32(sample.1.height))
            try rig.rollStore.insertFrame(Frame(rollID: rollID, seq: index + 1, photoID: photo.id))
        }
        let runner = DevelopRunner(
            rollStore: rig.rollStore, photoStore: rig.photoStore, processor: DevelopRunner.liveProcessor())
        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        try await runner.pump()

        let task = try #require(try rig.rollStore.developTask(taskID))
        #expect(task.status == "done" && task.doneCount == 3 && task.failedCount == 0)
        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.count == 3)
        var evidence = "[W10 extreme] \(filmID)"
        for (index, frame) in frames.enumerated() {
            #expect(frame.renderStatus == "rendered", "\(samples[index].0) 被降级/误判：\(frame.qcReasons ?? "nil")")
            #expect(frame.qcReasons?.contains("非有限数值") != true)
            #expect(frame.qcReasons?.contains("输出异常平坦") != true)
            let name = try #require(frame.renderedPath)
            let data = try Data(contentsOf: rig.rollStore.renderedDirectory.appendingPathComponent(name))
            #expect(TestImageFactory.isCompleteImageFile(data))
            let image = try ImageCodec.decode(data)
            #expect(image.width == 16 && image.height == 12)
            #expect(image.pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            let low = image.pixels.min() ?? .nan
            let high = image.pixels.max() ?? .nan
            evidence += "\n\(samples[index].0): status=\(frame.renderStatus), range=\(low)...\(high), qc=\(frame.qcReasons ?? "none")"
        }
        let verification = try rig.photoStore.verify()
        #expect(verification.recordCount == 3 && verification.fileCount == 3)
        #expect(verification.corruptFiles.isEmpty && verification.recordsMissingFile.isEmpty && verification.filesMissingRecord.isEmpty)
        let recovery = try rig.rollStore.recover()
        #expect(recovery.removedTmp == 0 && recovery.orphanRenders == 0 && recovery.resetFrames == 0)
        print(evidence)
        Attachment.record(evidence, named: "extreme-\(filmID).txt")
    }
}
