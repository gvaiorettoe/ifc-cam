//
//  RecentlyDeletedTests.swift
//  IFC CamTests
//
//  普通模式「最近删除」：剩余天数口径与批量恢复 / 永久删除（选中或全部）。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("最近删除：剩余天数与批量操作")
@MainActor
struct RecentlyDeletedTests {

    private let day: TimeInterval = 24 * 60 * 60

    @Test("剩余天数：刚删除 30 天，过 12 天剩 18 天，最后不足一天仍显示 1 天，到期为 0")
    func daysRemaining() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        #expect(RecentlyDeletedPolicy.daysRemaining(deletedAt: now, now: now) == 30)
        #expect(RecentlyDeletedPolicy.daysRemaining(deletedAt: now - 12 * day, now: now) == 18)
        #expect(RecentlyDeletedPolicy.daysRemaining(deletedAt: now - 29.5 * day, now: now) == 1)
        #expect(RecentlyDeletedPolicy.daysRemaining(deletedAt: now - 30 * day, now: now) == 0)
        #expect(RecentlyDeletedPolicy.daysRemaining(deletedAt: now - 40 * day, now: now) == 0)
    }

    private func makeLibrary() async throws -> (library: NormalPhotoLibrary, directory: URL, ids: [String]) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-recently-deleted-\(UUID().uuidString)", isDirectory: true)
        let library = NormalPhotoLibrary(directory: directory)
        var ids: [String] = []
        for index in 0..<3 {
            let captured = CapturedPhoto(
                data: try TestImageFactory.makeHEIF(index: index),
                orientation: 1,
                width: Int32(TestImageFactory.width),
                height: Int32(TestImageFactory.height))
            ids.append(try await library.save(captured, filmSimID: nil).id)
        }
        for id in ids { try await library.delete(photoID: id) }
        return (library, directory, ids)
    }

    @Test("批量恢复选中的照片：回到图库，其余留在最近删除")
    func restoreSelected() async throws {
        let (library, directory, ids) = try await makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(library.photos.isEmpty)

        try await library.restore(photoIDs: [ids[0], ids[2]])

        #expect(Set(library.photos.map(\.id)) == [ids[0], ids[2]])
        #expect(library.recentlyDeletedPhotos.map(\.id) == [ids[1]])
        // 重新打开库仍是同一结果（已落库）
        let reopened = NormalPhotoLibrary(directory: directory)
        #expect(reopened.recentlyDeletedPhotos.map(\.id) == [ids[1]])
    }

    @Test("全部永久删除：记录与原图一并移除，最近删除清空")
    func deleteAllPermanently() async throws {
        let (library, directory, ids) = try await makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try #require(library.store)
        let files = try ids.map { try #require(try store.photo(id: $0)).fileName }

        try await library.deletePermanently(photoIDs: ids)

        #expect(library.recentlyDeletedPhotos.isEmpty)
        #expect(library.photos.isEmpty)
        for name in files {
            #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path))
        }
        #expect(try store.count() == 0)
    }

    @Test("批量恢复中途遇到不存在的照片：已恢复的照常刷新到图库，再报错")
    func partialRestoreStillRefreshes() async throws {
        let (library, directory, ids) = try await makeLibrary()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: (any Error).self) {
            try await library.restore(photoIDs: [ids[0], "missing-photo", ids[1]])
        }

        #expect(library.photos.map(\.id) == [ids[0]])
        #expect(Set(library.recentlyDeletedPhotos.map(\.id)) == [ids[1], ids[2]])
    }
}
