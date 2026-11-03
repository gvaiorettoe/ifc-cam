//
//  NormalTwinTests.swift
//  IFC CamTests
//
//  半格·随拍随记（§3.1）与普通模式偏好的持久化/排版：
//  ① PhotoStore v8：同格分组 ID、旁注写入与清空、同格查询、删除（记录+原图+实况视频+记忆级联）
//  ② NormalPhotoLibrary 透传：保存归组、写旁注、清分组、删除后列表与成片缓存同步
//  ③ TwinLayout：屏幕排版不读取照片 EXIF；锁定保持竖屏时恒上下，解锁横屏后左右
//  ④ AppSettings：normal.filmSimID / liveOn / halfMode 持久化（对齐 Web localStorage）
//

import Foundation
import Testing
import UIKit
@testable import IFC_Cam

@Suite("拍摄方向")
struct CaptureRotationTests {
    @Test("横持手机时即使界面仍为竖屏，也按实际握持方向写入 EXIF")
    func physicalOrientationWins() {
        #expect(CaptureRotation.angle(device: .landscapeLeft, interface: .portrait) == 0)
        #expect(CaptureRotation.angle(device: .landscapeRight, interface: .portrait) == 180)
        #expect(CaptureRotation.angle(device: .portrait, interface: .landscapeLeft) == 90)
        #expect(CaptureRotation.angle(device: .unknown, interface: .landscapeLeft) == 180)
    }
}

// MARK: - ① PhotoStore v8

@Suite("半格随拍随记：PhotoStore 分组与旁注")
struct NormalTwinStoreTests {

    private func makeStore() throws -> (PhotoStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-twin-\(UUID().uuidString)", isDirectory: true)
        return (try PhotoStore(directory: directory), directory)
    }

    private func capture(index: Int) throws -> CapturedPhoto {
        CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: index),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
    }

    @Test("保存带同格分组 ID；旁注写入、去空白、清空归一为 nil，重启后仍在")
    func groupAndNoteRoundtrip() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try store.savePhoto(data: capture(index: 1).data, halfframeGroupID: "g1")
        #expect(first.halfframeGroupID == "g1")
        #expect(first.note == nil)

        try store.updateNote(photoID: first.id, note: "  云很好看  ")
        #expect(try store.photo(id: first.id)?.note == "云很好看")
        try store.updateNote(photoID: first.id, note: "   ")
        #expect(try store.photo(id: first.id)?.note == nil)

        try store.updateNote(photoID: first.id, note: "晚霞")
        let reopened = try PhotoStore(directory: directory)
        #expect(try reopened.photo(id: first.id)?.note == "晚霞")
        #expect(try reopened.photo(id: first.id)?.halfframeGroupID == "g1")
    }

    @Test("同格查询按落库升序；清分组后不再归组；135 单张无分组")
    func pairingQueryAndUnassign() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try store.savePhoto(data: capture(index: 2).data, halfframeGroupID: "g1")
        Thread.sleep(forTimeInterval: 0.01)
        let second = try store.savePhoto(data: capture(index: 3).data, halfframeGroupID: "g1")
        let other = try store.savePhoto(data: capture(index: 4).data)

        #expect(other.halfframeGroupID == nil)
        #expect(try store.pairedPhotos(groupID: "g1").map(\.id) == [first.id, second.id])

        // 「保存为 135 画幅」= 清分组，照片保留
        try store.assignHalfframeGroup(photoID: first.id, groupID: nil)
        #expect(try store.photo(id: first.id) != nil)
        #expect(try store.pairedPhotos(groupID: "g1").map(\.id) == [second.id])
    }

    @Test("删除照片：记录、原图、实况配对视频一并移除，记忆条目级联，对账干净")
    func deleteRemovesEverything() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let saved = try store.savePhoto(
            data: capture(index: 5).data,
            liveVideoData: Data("fake-mov".utf8),
            halfframeGroupID: "g1"
        )
        _ = try store.addMemoryEntry(photoID: saved.id, memoryID: nil, text: "备忘", stickers: [])
        let fileURL = store.fileURL(for: saved)
        let videoURL = try #require(store.liveVideoURL(for: saved))
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(FileManager.default.fileExists(atPath: videoURL.path))

        try store.deletePhoto(id: saved.id)
        #expect(try store.photo(id: saved.id) == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: videoURL.path))
        #expect(try store.allMemoryEntries().isEmpty)
        let report = try store.verify()
        #expect(report.recordCount == 0)
        #expect(report.filesMissingRecord.isEmpty)

        // 删不存在的照片要报错，不能静默成功
        #expect(throws: PhotoStore.StoreError.self) { try store.deletePhoto(id: saved.id) }
    }
}

// MARK: - ② NormalPhotoLibrary 透传

@Suite("半格随拍随记：库层透传")
@MainActor
struct NormalTwinLibraryTests {

    private func makeLibrary() throws -> (NormalPhotoLibrary, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-twinlib-\(UUID().uuidString)", isDirectory: true)
        return (NormalPhotoLibrary(directory: directory), directory)
    }

    private func capture(index: Int) throws -> CapturedPhoto {
        CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: index),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
    }

    @Test("保存归组、写旁注、清分组、删除都反映到内存列表")
    func passthrough() async throws {
        let (library, directory) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = try await library.save(try capture(index: 11), filmSimID: "moji400",
                                           halfframeGroupID: "g1")
        #expect(library.photos.first?.halfframeGroupID == "g1")

        try await library.updateNote(photoID: first.id, note: "这一刻")
        #expect(library.photos.first?.note == "这一刻")

        // 再拍一张：同格同款滤镜
        let second = try await library.save(try capture(index: 12),
                                            filmSimID: library.photos.first?.filmSimID,
                                            halfframeGroupID: "g1")
        let paired = try await library.pairedPhotos(groupID: "g1")
        #expect(paired.map(\.id).sorted() == [first.id, second.id].sorted())

        try await library.assignHalfframeGroup(photoID: first.id, groupID: nil)
        #expect(library.photos.first { $0.id == first.id }?.halfframeGroupID == nil)

        // 普通删除先进入最近删除并保留文件；明确永久删除才清掉落盘成片。
        _ = try await library.finalImageData(for: second)
        let finalDir = directory.appendingPathComponent("rendered-final", isDirectory: true)
        #expect(try !FileManager.default.contentsOfDirectory(atPath: finalDir.path).isEmpty)
        try await library.delete(photoID: second.id)
        #expect(library.photos.allSatisfy { $0.id != second.id })
        #expect(library.recentlyDeletedPhotos.map(\.id) == [second.id])
        #expect(try library.store?.photo(id: second.id)?.deletedAt != nil)
        #expect(try !FileManager.default.contentsOfDirectory(atPath: finalDir.path).isEmpty)

        try await library.deletePermanently(photoID: second.id)
        #expect(try library.store?.photo(id: second.id) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: finalDir.path).isEmpty)
    }
}

// MARK: - ③ TwinLayout 排版方向

@Suite("半格排版方向判定")
struct TwinLayoutTests {

    @Test("拼图导出按 EXIF 转正后的可视宽高判定")
    func orientationMatrix() {
        // 直出横拍（无旋转标记，原始宽 > 高）
        #expect(TwinLayout.isLandscape(orientation: 1, width: 4032, height: 3024))
        // 倒置横拍（180°，宽高不互换）
        #expect(TwinLayout.isLandscape(orientation: 3, width: 4032, height: 3024))
        // 竖拍（旋转 90/270 系：原始宽 > 高但可视高 > 宽）
        #expect(!TwinLayout.isLandscape(orientation: 6, width: 4032, height: 3024))
        #expect(!TwinLayout.isLandscape(orientation: 8, width: 4032, height: 3024))
        // 原始竖幅（无旋转标记）
        #expect(!TwinLayout.isLandscape(orientation: 1, width: 3024, height: 4032))
        // 原始竖幅 + 旋转标记 → 可视横拍
        #expect(TwinLayout.isLandscape(orientation: 6, width: 3024, height: 4032))
        // 方向缺失按 1（正向）处理
        #expect(TwinLayout.isLandscape(orientation: 0, width: 4032, height: 3024))
        #expect(!TwinLayout.isLandscape(orientation: 0, width: 3024, height: 4032))
    }

    @Test("锁定时保持竖屏页面恒上下；解锁后界面横屏才左右")
    func screenOrientationMatrix() {
        // 系统旋转锁定时，横握手机仍为竖屏页面，不能改成左右。
        #expect(!TwinLayout.usesSideBySide(containerSize: CGSize(width: 390, height: 844)))
        #expect(TwinLayout.usesSideBySide(containerSize: CGSize(width: 844, height: 390)))
        #expect(!TwinLayout.usesSideBySide(containerSize: CGSize(width: 500, height: 500)))
    }
}

// MARK: - ④ 普通模式偏好持久化

@Suite("普通模式偏好持久化")
@MainActor
struct NormalPreferenceTests {

    @Test("胶片选择 / 实况 / 半格开关跨实例保留；胶片置 nil 清键")
    func persistAcrossInstances() {
        let suiteName = "ifccam-normal-prefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.normalFilmSimID == nil)
        #expect(!settings.normalLiveOn)
        #expect(!settings.normalHalfMode)

        settings.normalFilmSimID = "moji400"
        settings.normalLiveOn = true
        settings.normalHalfMode = true

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.normalFilmSimID == "moji400")
        #expect(reloaded.normalLiveOn)
        #expect(reloaded.normalHalfMode)

        reloaded.normalFilmSimID = nil
        #expect(AppSettings(defaults: defaults).normalFilmSimID == nil)
    }
}
