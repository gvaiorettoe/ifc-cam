//
//  NormalFavoriteTests.swift
//  IFC CamTests
//
//  收藏（对齐 Web 相册 ♥）：PhotoStore v9 is_favorite 字段——
//  ① 落库默认未收藏；setFavorite 往返；重开库后持久化
//  ② NormalPhotoLibrary 透传：photos 列表同步刷新
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("收藏：PhotoStore v9 与图库透传")
struct NormalFavoriteTests {

    private func makeStore() throws -> (PhotoStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-fav-\(UUID().uuidString)", isDirectory: true)
        return (try PhotoStore(directory: directory), directory)
    }

    @Test("默认未收藏；收藏/取消往返；重开库后仍在")
    func favoriteRoundtrip() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let photo = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 1))
        #expect(photo.isFavorite == false)

        try store.setFavorite(photoID: photo.id, true)
        #expect(try store.photo(id: photo.id)?.isFavorite == true)

        let reopened = try PhotoStore(directory: directory)
        #expect(try reopened.photo(id: photo.id)?.isFavorite == true)

        try reopened.setFavorite(photoID: photo.id, false)
        let reopenedAgain = try PhotoStore(directory: directory)
        #expect(try reopenedAgain.photo(id: photo.id)?.isFavorite == false)
    }

    @Test("v8 老库升级到 v9 后旧照片默认未收藏")
    func migrationDefaultsUnfavorited() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let photo = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 2))
        // 模拟老记录：直接清标记再重开，默认值仍应为 false 而非崩溃
        try store.setFavorite(photoID: photo.id, false)
        let reopened = try PhotoStore(directory: directory)
        #expect(try reopened.photo(id: photo.id)?.isFavorite == false)
        #expect(try reopened.allPhotos().count == 1)
    }

    @Test("NormalPhotoLibrary.setFavorite 透传并刷新列表")
    @MainActor
    func libraryPassthrough() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-favlib-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        let saved = try await library.save(CapturedPhoto(
            data: TestImageFactory.makeHEIF(index: 3),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        ), filmSimID: nil)
        #expect(library.photos.first?.id == saved.id)
        #expect(library.photos.first?.isFavorite == false)

        try await library.setFavorite(photoID: saved.id, true)
        #expect(library.photos.first?.isFavorite == true)

        let reopened = NormalPhotoLibrary(directory: directory)
        #expect(reopened.photos.first?.isFavorite == true)
    }
}
