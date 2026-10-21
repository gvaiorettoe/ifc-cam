import Foundation
import Testing
@testable import IFC_Cam

@Suite("回忆记录持久化")
@MainActor
struct MemoryEntryStoreTests {
    @Test("保存文字与贴图，重启照片库后保持新到旧顺序")
    func persistsAcrossReopen() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-memory-entries-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        let photo = try await savePhoto(index: 21, to: library)
        let older = try await library.addMemoryEntry(
            to: photo.id,
            memoryID: "day:2026-10-20",
            text: "  海边的风很轻  ",
            stickers: ["🌊", "🎞️"]
        )
        let newer = try await library.addMemoryEntry(
            to: photo.id,
            memoryID: "day:2026-10-20",
            text: "傍晚又回去看了一眼",
            stickers: []
        )

        #expect(older.id != nil)
        #expect(older.text == "海边的风很轻")
        #expect(older.stickers == ["🌊", "🎞️"])
        #expect(library.memoryEntriesByPhotoID[photo.id]?.map(\.id) == [newer.id, older.id])

        let reopened = NormalPhotoLibrary(directory: directory)
        #expect(reopened.memoryEntriesByPhotoID[photo.id]?.map(\.id) == [newer.id, older.id])
        let entries = try await reopened.memoryEntries(for: photo.id)
        #expect(entries.map(\.id) == [newer.id, older.id])
        #expect(entries.last?.text == "海边的风很轻")
        #expect(entries.last?.stickers == ["🌊", "🎞️"])
    }

    @Test("空记录、贴纸数量与长度、缺失照片都会被拒绝")
    func validationAndMissingPhoto() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-memory-invalid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        let photo = try await savePhoto(index: 22, to: library)

        await #expect(throws: MemoryEntryError.self) {
            try await library.addMemoryEntry(to: photo.id, memoryID: nil, text: "  ", stickers: [])
        }
        await #expect(throws: MemoryEntryError.self) {
            try await library.addMemoryEntry(to: photo.id, memoryID: nil, text: "", stickers: Array(repeating: "✨", count: 21))
        }
        await #expect(throws: MemoryEntryError.self) {
            try await library.addMemoryEntry(to: photo.id, memoryID: nil, text: "", stickers: [String(repeating: "长", count: 25)])
        }
        await #expect(throws: PhotoStore.StoreError.self) {
            try await library.addMemoryEntry(to: "missing", memoryID: nil, text: "不存在", stickers: [])
        }
        let entries = try await library.memoryEntries(for: photo.id)
        #expect(entries.isEmpty)
    }

    private func savePhoto(index: Int, to library: NormalPhotoLibrary) async throws -> PhotoRecord {
        let captured = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: index),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
        return try await library.save(captured, filmSimID: nil)
    }
}
