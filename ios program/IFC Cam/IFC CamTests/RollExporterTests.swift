//
//  RollExporterTests.swift
//  IFC CamTests
//
//  整卷导出到系统相册（待办清单 D7）：
//  ① 整卷导出成功——新建以卷名命名的相册，成片按帧序号顺序写入，报告无失败
//  ② 部分失败——报告带失败帧序号；retryFailed 只补失败项，成功项不重复写
//  ③ 同步命名——卷改名后再导出，原相册被重命名而不是新建（相册 ID 不变）
//  ④ 边界——拍摄中卷拒导出、无成片帧报错、权限拒绝报 permissionDenied
//  ⑤ 相册映射持久化 + 资产去重——换 exporter 实例（重启语义）仍复用原相册；
//     重复整卷导出不重复写入（2026-10-22 接真阻塞项，取代旧「由用户主导」口径）
//  ⑥ 去重边界——系统侧删掉单张资产后再导出，只补回被删帧，其余跳过
//  ⑦ 去重边界——系统侧删掉整个相册后再导出，新建相册并挂回既有资产（不新建资产）
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("整卷导出：系统相册")
struct RollExporterTests {

    // MARK: - 内存假图库

    private struct FakeWriteError: Error {}

    private final class FakeSystemPhotoLibrary: SystemPhotoLibrary {
        struct Album {
            var name: String
            var images: [String] = []
            var assetIDs: [String] = []
        }
        var permissionGranted = true
        private(set) var albums: [String: Album] = [:]
        /// 图库资产登记表：assetID → 文件名（去重断言用）。
        private(set) var assets: [String: String] = [:]
        var failOnFileNames: Set<String> = []
        private var nextID = 1

        var albumCount: Int { albums.count }
        var assetCount: Int { assets.count }

        func ensureAddPermission() async -> Bool { permissionGranted }

        func findAlbumID(named: String) -> String? {
            albums.first { $0.value.name == named }?.key
        }

        func createAlbum(named: String) throws -> String {
            let id = "album-\(nextID)"
            nextID += 1
            albums[id] = Album(name: named)
            return id
        }

        func albumName(id: String) -> String? { albums[id]?.name }

        func renameAlbum(id: String, to newName: String) throws {
            albums[id]?.name = newName
        }

        func assetExists(id: String) -> Bool { assets[id] != nil }

        func addImage(at url: URL, toAlbumID: String) throws -> String {
            let name = url.lastPathComponent
            if failOnFileNames.contains(name) { throw FakeWriteError() }
            let id = "asset-\(nextID)"
            nextID += 1
            assets[id] = name
            albums[toAlbumID]?.images.append(name)
            albums[toAlbumID]?.assetIDs.append(id)
            return id
        }

        func addExistingAsset(id: String, toAlbumID: String) throws {
            guard let name = assets[id], albums[toAlbumID] != nil else { throw FakeWriteError() }
            albums[toAlbumID]?.images.append(name)
            albums[toAlbumID]?.assetIDs.append(id)
        }

        func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) throws {
            albums[toAlbumID ?? ""]?.images.append(photoURL.lastPathComponent)
        }

        // MARK: 测试辅助：模拟用户在系统侧的删除

        /// 删除单个资产（同时从所在相册移除）。
        func removeAsset(id: String) {
            assets[id] = nil
            for key in albums.keys {
                if let index = albums[key]?.assetIDs.firstIndex(of: id) {
                    albums[key]?.assetIDs.remove(at: index)
                    albums[key]?.images.remove(at: index)
                }
            }
        }

        /// 删除整个相册（iOS 语义：删册不删资产，资产仍留图库）。
        func removeAlbum(id: String) {
            albums[id] = nil
        }
    }

    // MARK: - 装配

    private struct Rig {
        let root: URL
        let rollStore: RollStore
        let library: FakeSystemPhotoLibrary
        let exporter: RollExporter
    }

    @MainActor
    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-roll-export", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let library = FakeSystemPhotoLibrary()
        let exporter = RollExporter(
            rollStore: rollStore,
            library: library,
            albumStoreDirectory: root.appendingPathComponent("rolls", isDirectory: true)
        )
        return Rig(root: root, rollStore: rollStore, library: library, exporter: exporter)
    }

    /// developed 卷 + N 帧已渲染成片（真实文件落 renderedDirectory）。
    /// 返回 (rollID, 帧序号 → 成片文件名)。
    @MainActor
    private func makeDevelopedRoll(_ rig: Rig, name: String = "导出验证卷",
                                   frameCount: Int = 3) throws -> (Int64, [Int: String]) {
        let rollID = try rig.rollStore.insertRoll(
            Roll(name: name, filmID: "nuanyang400", capacity: frameCount,
                 shotCount: frameCount, status: "developed")
        )
        var names: [Int: String] = [:]
        for seq in 1...frameCount {
            let renderedName = try rig.rollStore.saveRendered(TestImageFactory.makeHEIF(index: seq))
            _ = try rig.rollStore.insertFrame(Frame(rollID: rollID, seq: seq, photoID: nil))
            var frame = try rig.rollStore.frames(rollID: rollID).first { $0.seq == seq }
            frame?.renderStatus = "rendered"
            frame?.renderedPath = renderedName
            if let frame { try rig.rollStore.updateFrame(frame) }
            names[seq] = renderedName
        }
        return (rollID, names)
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    // MARK: - 用例

    @MainActor
    @Test("整卷导出：建卷名相册，按帧序号写入全部成片")
    func fullExport() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, names) = try makeDevelopedRoll(rig)

        let report = try await rig.exporter.export(rollID: rollID)

        #expect(report.isFullSuccess)
        #expect(report.total == 3)
        #expect(report.albumName == "导出验证卷")
        #expect(report.alreadyExportedSeqs.isEmpty)
        #expect(rig.library.albumCount == 1)
        let album = rig.library.albums.values.first
        #expect(album?.name == "导出验证卷")
        #expect(album?.images == [names[1], names[2], names[3]].compactMap { $0 })
        #expect(rig.library.assetCount == 3)
    }

    @MainActor
    @Test("部分失败：报告带失败帧序号；retryFailed 只补失败项")
    func partialFailureAndRetry() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, names) = try makeDevelopedRoll(rig)
        // 第 2 帧写入失败
        rig.library.failOnFileNames = [names[2]].compactMap { $0 }.reduce(into: Set<String>()) { $0.insert($1) }

        let first = try await rig.exporter.export(rollID: rollID)
        #expect(first.total == 3)
        #expect(first.succeededSeqs == [1, 3])
        #expect(first.failedSeqs == [2])
        #expect(!first.isFullSuccess)

        // 修复后只重试失败项：只多写第 2 帧，成功项不重复
        rig.library.failOnFileNames = []
        let retry = try await rig.exporter.retryFailed(of: first)
        #expect(retry.total == 1)
        #expect(retry.succeededSeqs == [2])
        #expect(retry.isFullSuccess)

        let album = rig.library.albums.values.first
        #expect(album?.images.count == 3)
        #expect(album?.images.filter { $0 == names[2] }.count == 1)
    }

    @MainActor
    @Test("同步命名：卷改名后再导出，原相册重命名而不新建")
    func renameSync() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, _) = try makeDevelopedRoll(rig)
        _ = try await rig.exporter.export(rollID: rollID)
        let originalAlbumID = rig.library.albums.keys.first
        #expect(rig.library.albumCount == 1)

        // 卷改名 → 再次导出（去重命中：相册重命名，内容不翻倍）
        var roll = try rig.rollStore.roll(rollID)
        roll?.name = "改名后的卷"
        if let roll { try rig.rollStore.updateRoll(roll) }
        let report = try await rig.exporter.export(rollID: rollID)

        #expect(rig.library.albumCount == 1)
        #expect(originalAlbumID != nil)
        #expect(rig.library.albumName(id: originalAlbumID!) == "改名后的卷")
        #expect(report.alreadyExportedSeqs == [1, 2, 3])
        #expect(rig.library.albums.values.first?.images.count == 3)
    }

    @MainActor
    @Test("边界：拍摄中卷拒导出、无成片报错、权限拒绝")
    func guards() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }

        // 拍摄中卷（决策 #30：导出入口不可见）
        let shootingID = try rig.rollStore.insertRoll(
            Roll(name: "在拍卷", filmID: "nuanyang400", capacity: 3, shotCount: 1))
        await #expect(throws: RollExportError.rollNotDeveloped) {
            _ = try await rig.exporter.export(rollID: shootingID)
        }

        // developed 但无已渲染帧
        let emptyID = try rig.rollStore.insertRoll(
            Roll(name: "空卷", filmID: "nuanyang400", capacity: 3, shotCount: 3, status: "developed"))
        await #expect(throws: RollExportError.noRenderedFrames) {
            _ = try await rig.exporter.export(rollID: emptyID)
        }

        // 权限拒绝
        rig.library.permissionGranted = false
        let (developedID, _) = try makeDevelopedRoll(rig, name: "权限卷")
        await #expect(throws: RollExportError.permissionDenied) {
            _ = try await rig.exporter.export(rollID: developedID)
        }
        #expect(rig.library.albumCount == 0)
    }

    @MainActor
    @Test("相册映射持久化 + 资产去重：重启语义复用原相册，重复导出不重复写")
    func albumRecordPersistenceAndDedup() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, _) = try makeDevelopedRoll(rig)
        _ = try await rig.exporter.export(rollID: rollID)
        #expect(rig.library.albumCount == 1)

        // 新 exporter 实例（模拟重启），同一 albumStore 目录与同一图库
        let restarted = RollExporter(
            rollStore: rig.rollStore,
            library: rig.library,
            albumStoreDirectory: rig.root.appendingPathComponent("rolls", isDirectory: true)
        )
        let report = try await restarted.export(rollID: rollID)
        #expect(report.isFullSuccess)
        #expect(rig.library.albumCount == 1)
        // 去重（2026-10-22 接真阻塞项）：三帧全部识别为已导出并跳过，相册不翻倍
        #expect(report.alreadyExportedSeqs == [1, 2, 3])
        #expect(report.succeededSeqs.isEmpty)
        #expect(rig.library.albums.values.first?.images.count == 3)
        #expect(rig.library.assetCount == 3)
    }

    @MainActor
    @Test("去重边界：系统侧删掉单张资产后再导出，只补回被删帧")
    func reexportAfterAssetDeleted() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, names) = try makeDevelopedRoll(rig)
        _ = try await rig.exporter.export(rollID: rollID)
        let seq2AssetID = rig.library.albums.values.first?.assetIDs[1]
        #expect(seq2AssetID != nil)

        // 用户在系统相册删掉第 2 帧
        rig.library.removeAsset(id: seq2AssetID!)
        #expect(rig.library.albums.values.first?.images.count == 2)
        #expect(rig.library.assetCount == 2)

        let report = try await rig.exporter.export(rollID: rollID)
        // 只有被删的第 2 帧重新写入，其余跳过
        #expect(report.alreadyExportedSeqs == [1, 3])
        #expect(report.succeededSeqs == [2])
        #expect(report.failedSeqs.isEmpty)
        let images = rig.library.albums.values.first?.images ?? []
        #expect(images.count == 3)
        #expect(images.filter { $0 == names[2] }.count == 1)
        // 补写登记了新资产 ID，旧资产不复活
        #expect(rig.library.assetCount == 3)
    }

    @MainActor
    @Test("去重边界：系统侧删掉整个相册后再导出，新册挂回既有资产不重复建")
    func reexportAfterAlbumDeleted() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let (rollID, names) = try makeDevelopedRoll(rig)
        _ = try await rig.exporter.export(rollID: rollID)
        let oldAlbumID = rig.library.albums.keys.first
        #expect(oldAlbumID != nil)

        // 用户删掉整个相册（iOS 语义：资产仍留图库）
        rig.library.removeAlbum(id: oldAlbumID!)
        #expect(rig.library.albumCount == 0)

        let report = try await rig.exporter.export(rollID: rollID)
        #expect(report.isFullSuccess)
        #expect(rig.library.albumCount == 1)
        #expect(rig.library.albums.keys.first != oldAlbumID)
        // 既有资产直接挂入新册：不新建资产、不重复写入
        #expect(report.succeededSeqs == [1, 2, 3])
        #expect(report.alreadyExportedSeqs.isEmpty)
        #expect(rig.library.assetCount == 3)
        #expect(rig.library.albums.values.first?.images == [names[1], names[2], names[3]].compactMap { $0 })
    }
}
