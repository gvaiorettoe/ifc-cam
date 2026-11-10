//
//  LivePhotoExportTests.swift
//  IFC CamTests
//
//  Live Photo 双轨导出（决策 #2 / #32）：
//  ① 实况配对保存——照片 + mov 同纪律落盘，记录带 liveVideoName，一致性对账干净
//  ② 配对对账——mov 丢失时 verify 命中、recover 清字段保照片；孤儿 mov 被清除
//  ③ 回滚——DB 提交前注入崩溃：照片与 mov 都不留、无记录
//  ④ 系统相册轨——成对资源（照片 + pairedVideo）写入，albumID 透传；权限拒绝报错
//  ⑤ 社交轨——1.2 秒源视频生成 3 秒循环 MP4：时长达标、文件存在、含视频轨
//

import AVFoundation
import Foundation
import Testing
@testable import IFC_Cam

@Suite("Live Photo：配对存储与双轨导出")
struct LivePhotoExportTests {

    // MARK: - 内存假图库（成对资源记录）

    private final class FakeLiveLibrary: SystemPhotoLibrary {
        struct Pair {
            let photoName: String
            let videoName: String
            let albumID: String?
        }
        var permissionGranted = true
        private(set) var pairs: [Pair] = []

        func ensureAddPermission() async -> Bool { permissionGranted }
        func findAlbumID(named: String) -> String? { nil }
        func createAlbum(named: String) throws -> String { "album-1" }
        func albumName(id: String) -> String? { nil }
        func renameAlbum(id: String, to newName: String) throws {}
        func addImage(at url: URL, toAlbumID: String) throws -> String { "live-asset" }
        func assetExists(id: String) -> Bool { false }
        func addExistingAsset(id: String, toAlbumID: String) throws {}
        func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) throws {
            pairs.append(.init(photoName: photoURL.lastPathComponent,
                               videoName: videoURL.lastPathComponent,
                               albumID: toAlbumID))
        }
    }

    // MARK: - 装配

    private func makeStore() throws -> (root: URL, store: PhotoStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-live-photo", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        return (root, store)
    }

    private func cleanup(_ root: URL) {
        try? FileManager.default.removeItem(at: root)
    }

    /// 生成 duration 秒的纯色测试视频（320×240，30fps）。
    private func makeTestVideo(duration: Double, at url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 320,
                kCVPixelBufferHeightKey as String: 240
            ]
        )
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)

        let frameCount = Int(duration * 30)
        var frame = 0
        while frame < frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pixelBuffer)
            if let buffer = pixelBuffer {
                CVPixelBufferLockBaseAddress(buffer, [])
                if let base = CVPixelBufferGetBaseAddress(buffer) {
                    let bytes = CVPixelBufferGetBytesPerRow(buffer) * 240
                    // 帧号进低字节，便于区分帧（绿底渐变）
                    memset(base, Int32(0x60 + frame % 40), bytes)
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                let time = CMTime(value: CMTimeValue(frame), timescale: 30)
                adaptor.append(buffer, withPresentationTime: time)
            }
            frame += 1
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed { throw writer.error! }
    }

    // MARK: - 用例

    @Test("实况配对保存：照片 + mov 落盘，对账干净")
    func pairedSave() async throws {
        let (root, store) = try makeStore()
        defer { cleanup(root) }
        let videoData = Data([0x00, 0x01, 0x02, 0x03])

        let record = try store.savePhoto(
            data: TestImageFactory.makeHEIF(index: 1),
            liveVideoData: videoData
        )

        #expect(record.liveVideoName == "\(record.id).mov")
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: record).path))
        let videoURL = try #require(store.liveVideoURL(for: record))
        #expect(try Data(contentsOf: videoURL) == videoData)
        let report = try store.verify()
        #expect(report.liveVideosMissing.isEmpty)
        #expect(report.filesMissingRecord.isEmpty)
    }

    @Test("配对对账：mov 丢失 verify 命中、recover 清字段保照片；孤儿 mov 被清除")
    func pairReconcile() async throws {
        let (root, store) = try makeStore()
        defer { cleanup(root) }
        let record = try store.savePhoto(
            data: TestImageFactory.makeHEIF(index: 2),
            liveVideoData: Data([0x0A])
        )
        let videoURL = try #require(store.liveVideoURL(for: record))

        // mov 丢失：verify 命中；recover 清字段、照片记录保留
        try FileManager.default.removeItem(at: videoURL)
        var report = try store.verify()
        #expect(report.liveVideosMissing == [record.id])
        _ = try store.recover()
        let kept = try store.photo(id: record.id)
        #expect(kept != nil)
        #expect(kept?.liveVideoName == nil)
        report = try store.verify()
        #expect(report.liveVideosMissing.isEmpty)

        // 孤儿 mov（无记录引用）：recover 删除
        let orphan = store.directory.appendingPathComponent("orphan.mov")
        try Data([0x0B]).write(to: orphan)
        let recovery = try store.recover()
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(recovery.orphanFiles == 1)
    }

    @Test("回滚：rename 后注入崩溃，recover 清掉照片与 mov 孤儿、无记录")
    func rollbackKeepsNoOrphans() async throws {
        let (root, store) = try makeStore()
        defer { cleanup(root) }
        // 模拟 kill -9：rename 完成、DB 未提交，进程当场死亡（F1 注入点语义）
        store.phaseHook = { phase in
            if phase == .renamed { throw InjectedCrash(phase: .renamed) }
        }

        #expect(throws: InjectedCrash.self) {
            _ = try store.savePhoto(
                data: TestImageFactory.makeHEIF(index: 3),
                liveVideoData: Data([0x0C])
            )
        }

        // 崩溃现场：配对 mov 由 savePhoto 统一 catch 当场回滚；
        // 照片文件（已改名、无记录）留待启动恢复清除
        let movLeft = try FileManager.default.contentsOfDirectory(
            atPath: store.directory.path
        ).filter { $0.hasSuffix(".mov") }
        #expect(movLeft.isEmpty)
        let recovery = try store.recover()
        #expect(recovery.orphanFiles == 1)
        let names = try FileManager.default.contentsOfDirectory(
            atPath: store.directory.path
        ).filter { $0.hasSuffix(".mov") || $0.hasSuffix(".heic") || $0.hasSuffix(".jpg") }
        #expect(names.isEmpty)
        #expect(try store.count() == 0)
    }

    @Test("配对视频写到一半被杀（残留 tmp_<id>.mov）：recover 不抛错，只清 tmp、不动正常实况")
    func recoverAfterInterruptedLiveVideoWrite() throws {
        let (root, store) = try makeStore()
        defer { cleanup(root) }
        let kept = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 5), liveVideoData: Data([0x0D]))
        // savePhoto 第一步：配对视频先写 tmp_<id>.mov，改名前进程被杀
        let leftover = store.directory.appendingPathComponent("tmp_\(UUID().uuidString).mov")
        try Data([0x0E]).write(to: leftover)

        let report = try store.recover()

        #expect(report.removedTmpFiles == 1)
        #expect(report.orphanFiles == 0)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        let reloaded = try #require(try store.photo(id: kept.id))
        #expect(reloaded.liveVideoName == kept.liveVideoName)
        let videoURL = try #require(store.liveVideoURL(for: reloaded))
        #expect(FileManager.default.fileExists(atPath: videoURL.path))
    }

    @Test("系统相册轨：成对资源写入，albumID 透传；权限拒绝")
    func systemAlbumTrack() async throws {
        let library = FakeLiveLibrary()
        let exporter = LivePhotoExporter(library: library)
        let photoURL = URL(fileURLWithPath: "/tmp/p.heic")
        let videoURL = URL(fileURLWithPath: "/tmp/p.mov")

        try await exporter.saveToSystemAlbum(photoURL: photoURL, videoURL: videoURL, albumID: "album-9")
        #expect(library.pairs.count == 1)
        #expect(library.pairs.first?.photoName == "p.heic")
        #expect(library.pairs.first?.videoName == "p.mov")
        #expect(library.pairs.first?.albumID == "album-9")

        library.permissionGranted = false
        await #expect(throws: LivePhotoExportError.permissionDenied) {
            try await exporter.saveToSystemAlbum(photoURL: photoURL, videoURL: videoURL)
        }
        #expect(library.pairs.count == 1)   // 权限拒绝后不再写入
    }

    @Test("社交轨：1.2 秒源视频生成 3 秒无缝循环 MP4")
    func socialLoopTrack() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-live-loop", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sourceURL = dir.appendingPathComponent("source.mov")
        try await makeTestVideo(duration: 1.2, at: sourceURL)

        let outputURL = dir.appendingPathComponent("loop.mp4")
        try await LiveLoopVideoMaker.makeLoopingMP4(
            sourceURL: sourceURL, outputURL: outputURL, targetDuration: 3.0, crossfade: 0.4
        )

        #expect(FileManager.default.fileExists(atPath: outputURL.path))
        #expect(try FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int ?? 0 > 0)
        let output = AVURLAsset(url: outputURL)
        let duration = try await output.load(.duration)
        #expect(duration.seconds > 2.8 && duration.seconds < 3.2)
        #expect(try await output.loadTracks(withMediaType: .video).isEmpty == false)
    }
}
