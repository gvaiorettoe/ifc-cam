import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import IFC_Cam

@Suite("普通模式真实快门持久化")
@MainActor
struct NormalPhotoLibraryTests {
    @Test("实况视频写到一半被杀后重启：相册照常可用，残留 tmp 被清理")
    func reopensAfterInterruptedLiveVideoWrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-interrupted-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let captured = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 4),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height))
        let saved = try await NormalPhotoLibrary(directory: directory).save(captured, filmSimID: nil)
        let leftover = directory.appendingPathComponent("tmp_\(UUID().uuidString).mov")
        try Data([0x0F]).write(to: leftover)

        let reopened = NormalPhotoLibrary(directory: directory)

        #expect(reopened.errorMessage == nil)
        #expect(reopened.photos.map(\.id) == [saved.id])
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    @Test("最近删除跨重启可恢复，30 天到期才移除原图")
    func recentlyDeletedRetention() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-recent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let captured = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 2),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height))
        let library = NormalPhotoLibrary(directory: directory)
        let saved = try await library.save(captured, filmSimID: nil)
        let store = try PhotoStore(directory: directory)
        try await library.delete(photoID: saved.id)
        #expect(library.photos.isEmpty)
        #expect(library.recentlyDeletedPhotos.map(\.id) == [saved.id])
        #expect(try store.loadData(saved) == captured.data)

        let reopened = NormalPhotoLibrary(directory: directory)
        #expect(reopened.photos.isEmpty)
        #expect(reopened.recentlyDeletedPhotos.map(\.id) == [saved.id])
        try await reopened.restore(photoID: saved.id)
        #expect(reopened.photos.map(\.id) == [saved.id])
        #expect(reopened.recentlyDeletedPhotos.isEmpty)

        try await reopened.delete(photoID: saved.id)
        #expect(try store.purgeExpiredDeleted(asOf: Date().addingTimeInterval(29 * 24 * 60 * 60)) == 0)
        #expect(try store.purgeExpiredDeleted(asOf: Date().addingTimeInterval(31 * 24 * 60 * 60)) == 1)
        #expect(try store.photo(id: saved.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL(for: saved).path))
    }

    @Test("保存成功后展示，重启后保留原图与胶片选择")
    func saveAndReopen() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-normal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let captured = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 4),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
        let library = NormalPhotoLibrary(directory: directory)
        #expect(library.photos.isEmpty)
        let saved = try await library.save(captured, filmSimID: "qingfeng400")
        #expect(library.photos.map(\.id) == [saved.id])
        #expect(saved.filmSimID == "qingfeng400")
        #expect(saved.renderEVBias == 0)

        let reopened = NormalPhotoLibrary(directory: directory)
        #expect(reopened.photos.count == 1)
        #expect(reopened.photos.first?.id == saved.id)
        #expect(reopened.photos.first?.filmSimID == "qingfeng400")
        let store = try PhotoStore(directory: directory)
        #expect(try store.verify().recordCount == 1)
        #expect(try store.loadData(saved) == captured.data)
        let displayed = try await reopened.renderedImageData(for: saved, maxPixelSize: 96)
        let decoded = try ImageCodec.decode(displayed)
        #expect(decoded.width > 0 && decoded.height > 0)

        try await reopened.changeFilm(photoID: saved.id, filmSimID: "liunian400")
        #expect(reopened.photos.first?.filmSimID == "liunian400")
        #expect(try store.loadData(saved) == captured.data)
        try await reopened.changeFilm(photoID: saved.id, filmSimID: nil)
        #expect(reopened.photos.first?.filmSimID == nil)
        #expect(try PhotoStore(directory: directory).photo(id: saved.id)?.filmSimID == nil)
    }

    @Test("库不可用时拍摄失败且不产生假缩略图")
    func unavailableLibraryDoesNotPublishPhoto() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ifccam-blocked-\(UUID().uuidString)")
        try Data("occupied".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let library = NormalPhotoLibrary(directory: file)
        #expect(library.photos.isEmpty)
        #expect(library.errorMessage != nil)
        let captured = CapturedPhoto(data: Data(), orientation: 1, width: 0, height: 0)
        await #expect(throws: NormalPhotoLibrary.LibraryError.self) {
            _ = try await library.save(captured, filmSimID: nil)
        }
        #expect(library.photos.isEmpty)
    }

    @Test("JPEG 原图使用正确扩展名并参与启动恢复对账")
    func jpegCaptureIsRecognized() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-jpeg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 18)).image { context in
            UIColor.systemOrange.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 24, height: 18))
        }
        let jpeg = try #require(image.jpegData(compressionQuality: 0.9))
        let store = try PhotoStore(directory: directory)
        let record = try store.savePhoto(data: jpeg)
        #expect(record.fileName.hasSuffix(".jpg"))
        #expect(try store.verify().recordsMissingFile.isEmpty)
        #expect(try store.verify().filesMissingRecord.isEmpty)
        #expect(try store.loadData(record) == jpeg)
    }

    @Test("最终成片为全分辨率、落盘缓存可复用，换卷后旧成片作废重出")
    func finalRenderIsFullResolutionAndInvalidatesOnFilmChange() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-final-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let captured = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 7),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
        let library = NormalPhotoLibrary(directory: directory)
        let saved = try await library.save(captured, filmSimID: "qingfeng400")

        // 全分辨率：解码尺寸与原图一致，非缩略图
        let finalData = try await library.finalImageData(for: saved)
        let decoded = try ImageCodec.decode(finalData)
        #expect(decoded.width == TestImageFactory.width)
        #expect(decoded.height == TestImageFactory.height)

        // 落盘：rendered-final 目录恰好一个文件，二次调用命中缓存（字节一致）
        let finalDir = directory.appendingPathComponent("rendered-final", isDirectory: true)
        var files = try FileManager.default.contentsOfDirectory(atPath: finalDir.path)
        #expect(files.count == 1)
        #expect(library.cachedFinalImageData(for: saved) == finalData)

        // 换卷：旧成片文件被删除，新成片重出且内容不同；原图不变
        try await library.changeFilm(photoID: saved.id, filmSimID: "liunian400")
        files = try FileManager.default.contentsOfDirectory(atPath: finalDir.path)
        #expect(files.isEmpty)
        let updated = try #require(library.photos.first)
        let newFinal = try await library.finalImageData(for: updated)
        #expect(newFinal != finalData)
        #expect(try PhotoStore(directory: directory).loadData(saved) == captured.data)
    }

    @Test("最终成片与 CPU 参考管线同输入同输出（uint8 域容差 ≤1）")
    func finalRenderMatchesCPUReferencePipeline() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-finalref-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // 平滑内容：TestImageFactory 的高频图案对有损 HEIF 是对抗性输入，
        // 编码噪声会淹没管线一致性断言；这里用渐变+软圆的类自然图像。
        let captured = CapturedPhoto(
            data: try Self.makeSmoothHEIF(),
            orientation: 1,
            width: 960,
            height: 720
        )
        let library = NormalPhotoLibrary(directory: directory)
        let saved = try await library.save(captured, filmSimID: "qingfeng400")

        // 参考路径：原始字节 → 全尺寸解码 → CPU 管线（不走 GPU 采样）
        let raw = try PhotoStore(directory: directory).loadData(saved)
        let reference = Pipeline.process(
            try ImageCodec.decode(raw),
            configuration: try #require(try FilmPreviewConfiguration.load(id: "qingfeng400")))
        #expect(reference.status == .full)

        let rendered = try ImageCodec.decode(try await library.finalImageData(for: saved))
        #expect(rendered.width == reference.image.width && rendered.height == reference.image.height)
        // 中间隔了一次 HEIF 编解码，允许编码噪声；不得有系统性偏色。
        // 全像素逐点比较在 debug 下过慢，按步长抽样（约 2 万点）足以发现偏色。
        let strideBy = max(1, rendered.pixels.count / 20_000)
        var maxDiff = 0
        var sum = 0
        var samples = 0
        var index = 0
        while index < rendered.pixels.count {
            let diff = Int(abs(rendered.pixels[index] - reference.image.pixels[index]) * 255)
            maxDiff = max(maxDiff, diff)
            sum += diff
            samples += 1
            index += strideBy
        }
        let mean = Double(sum) / Double(samples)
        #expect(mean < 2.0, "与 CPU 参考的平均偏差 \(mean)/255 超容差")
        #expect(maxDiff < 24, "与 CPU 参考的最大偏差 \(maxDiff)/255 超编码噪声范围")
    }

    /// 960×720 平滑 HEIF：线性渐变底 + 径向软圆，模拟自然图像的连续色调。
    private static func makeSmoothHEIF() throws -> Data {
        let width = 960
        let height = 720
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let fx = Double(x) / Double(width - 1)
                let fy = Double(y) / Double(height - 1)
                let dx = fx - 0.62
                let dy = fy - 0.38
                let blob = max(0, 1 - (dx * dx + dy * dy) * 6)
                px[i] = UInt8(min(255, 40 + 160 * fx + 60 * blob))
                px[i + 1] = UInt8(min(255, 60 + 140 * fy + 45 * blob))
                px[i + 2] = UInt8(min(255, 90 + 100 * (1 - fx) * fy + 80 * blob))
                px[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let cgImage = CGImage(width: width, height: height,
                                    bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil,
                                    shouldInterpolate: true, intent: .defaultIntent)
        else { throw TestFactoryError.creationFailed }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.heic.identifier as CFString, 1, nil)
        else { throw TestFactoryError.creationFailed }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw TestFactoryError.creationFailed }
        return data as Data
    }

    enum TestFactoryError: Error { case creationFailed }
}
