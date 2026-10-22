// 普通模式产品数据入口：原图持久化，胶片选择作为可更换的非破坏性参数。
import Foundation
import Observation

@MainActor
@Observable
final class NormalPhotoLibrary {
    private let photoStore: PhotoStore?
    @ObservationIgnored private var renderedCache: [String: Data] = [:]
    private(set) var photos: [PhotoRecord] = []
    private(set) var memoryEntriesByPhotoID: [String: [MemoryEntry]] = [:]
    private(set) var errorMessage: String?

    init(directory: URL? = nil) {
        let root = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("normal-captures", isDirectory: true)
        do {
            let store = try PhotoStore(directory: root)
            _ = try store.recover()
            photos = try store.allPhotos().reversed()
            memoryEntriesByPhotoID = Dictionary(grouping: try store.allMemoryEntries(), by: \.photoID)
            photoStore = store
        } catch {
            photoStore = nil
            errorMessage = String(localized: "library.unavailable")
            print("[NormalPhotoLibrary] startup failed: \(error)")
        }
    }

    /// 仅在 F1 原子写入及数据库提交成功后，才让照片出现在 UI。
    /// location 非 nil 时写入 EXIF 与记录列（决策 #22 足迹；导出系统相册不带，决策 #21）。
    /// halfframeGroupID 非 nil 时本张归入该半格同格组（§3.1 随拍随记）。
    @discardableResult
    func save(_ capture: CapturedPhoto, filmSimID: String?, location: LocationFix? = nil,
              halfframeGroupID: String? = nil) async throws -> PhotoRecord {
        guard let photoStore else { throw LibraryError.unavailable }
        let record = try await Task.detached(priority: .userInitiated) {
            try photoStore.savePhoto(
                data: capture.data,
                orientation: capture.orientation,
                width: capture.width,
                height: capture.height,
                renderEVBias: 0,
                filmSimID: filmSimID,
                liveVideoData: capture.livePhotoMovieData,
                location: location,
                takenAt: .now,   // 本机拍摄：拍摄时间 = 落库此刻（W6 四类时间戳独立）
                halfframeGroupID: halfframeGroupID
            )
        }.value
        photos.insert(record, at: 0)
        return record
    }

    /// 半格「记录一下」旁注写库并刷新内存列表（空串归一为 nil）。
    func updateNote(photoID: String, note: String?) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        let updated = try await Task.detached(priority: .userInitiated) {
            try photoStore.updateNote(photoID: photoID, note: note)
        }.value
        if let index = photos.firstIndex(where: { $0.id == photoID }) {
            photos[index] = updated
        }
    }

    /// 设置/清除半格同格分组（「保存为 135 画幅」= 清分组，照片保留）。
    func assignHalfframeGroup(photoID: String, groupID: String?) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        let updated = try await Task.detached(priority: .userInitiated) {
            try photoStore.assignHalfframeGroup(photoID: photoID, groupID: groupID)
        }.value
        if let index = photos.firstIndex(where: { $0.id == photoID }) {
            photos[index] = updated
        }
    }

    /// 同格另一张照片（半格再拍一张配对查询）。
    func pairedPhotos(groupID: String) async throws -> [PhotoRecord] {
        guard let photoStore else { throw LibraryError.unavailable }
        return try await Task.detached(priority: .userInitiated) {
            try photoStore.pairedPhotos(groupID: groupID)
        }.value
    }

    /// 删除照片（半格「放弃这张照片」）：记录、原图、实况配对视频与落盘成片一并移除。
    func delete(photoID: String) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        try await Task.detached(priority: .userInitiated) {
            try photoStore.deletePhoto(id: photoID)
        }.value
        removeFinalFiles(photoID: photoID)
        renderedCache = renderedCache.filter { !$0.key.hasPrefix("\(photoID)|") }
        photos.removeAll { $0.id == photoID }
        memoryEntriesByPhotoID.removeValue(forKey: photoID)
    }

    /// 足迹库取数口（决策 #22）：供 FootprintLibrary 共用同一 PhotoStore。
    var store: PhotoStore? { photoStore }

    func memoryEntries(for photoID: String) async throws -> [MemoryEntry] {
        guard let photoStore else { throw LibraryError.unavailable }
        return try await Task.detached(priority: .userInitiated) {
            try photoStore.memoryEntries(photoID: photoID)
        }.value
    }

    @discardableResult
    func addMemoryEntry(to photoID: String, memoryID: String?, text: String, stickers: [String]) async throws -> MemoryEntry {
        guard let photoStore else { throw LibraryError.unavailable }
        let entry = try await Task.detached(priority: .userInitiated) {
            try photoStore.addMemoryEntry(photoID: photoID, memoryID: memoryID, text: text, stickers: stickers)
        }.value
        memoryEntriesByPhotoID[photoID, default: []].insert(entry, at: 0)
        return entry
    }

    /// 原图与配方随时重新生成缩略图；不覆盖原图，也不把缓存当成数据源。
    func renderedImageData(for record: PhotoRecord, maxPixelSize: Int) async throws -> Data {
        let key = cacheKey(for: record, maxPixelSize: maxPixelSize)
        if let cached = renderedCache[key] { return cached }
        guard let photoStore else { throw LibraryError.unavailable }
        let data = try await Task.detached(priority: .utility) {
            let started = Date()
            let raw = try photoStore.loadData(record)
            let image = try ImageCodec.decodeThumbnail(raw, maxPixelSize: maxPixelSize)
            let decodedAt = Date()
            guard let configuration = try FilmPreviewConfiguration.load(id: record.filmSimID) else {
                return try ImageCodec.encodeHEIF(image)
            }
            let configuredAt = Date()
            let graded = Pipeline.process(image, configuration: configuration,
                                          sampler: MetalLUTSampler.shared)
            let gradedAt = Date()
            let output = try ImageCodec.encodeHEIF(graded.image)
            #if DEBUG
            print(String(format: "[GalleryRender] %@ %dpx decode %.0fms config %.0fms grade %.0fms encode %.0fms",
                         record.filmSimID ?? "none", maxPixelSize,
                         decodedAt.timeIntervalSince(started) * 1_000,
                         configuredAt.timeIntervalSince(decodedAt) * 1_000,
                         gradedAt.timeIntervalSince(configuredAt) * 1_000,
                         Date().timeIntervalSince(gradedAt) * 1_000))
            #endif
            return output
        }.value
        if renderedCache.count > 80 { renderedCache.removeAll() }
        renderedCache[key] = data
        return data
    }

    func cachedImageData(for record: PhotoRecord, maxPixelSize: Int) -> Data? {
        renderedCache[cacheKey(for: record, maxPixelSize: maxPixelSize)]
    }

    private func cacheKey(for record: PhotoRecord, maxPixelSize: Int) -> String {
        "\(record.id)|\(record.filmSimID ?? "none")|\(maxPixelSize)"
    }

    // MARK: - 全分辨率最终成片（F2 成片纪律：CPU 参考管线，HEIF 落盘缓存）

    /// 成片缓存目录：<库目录>/rendered-final/。文件名含胶片选择，换卷即失效。
    private func finalDirectory() throws -> URL {
        guard let photoStore else { throw LibraryError.unavailable }
        let dir = photoStore.directory.appendingPathComponent("rendered-final", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func finalFileURL(for record: PhotoRecord, directory: URL) -> URL {
        directory.appendingPathComponent("\(record.id)__\(record.filmSimID ?? "none").heic")
    }

    /// 已落盘的成片（无则 nil）；供显示层先取缓存再异步补全。
    func cachedFinalImageData(for record: PhotoRecord) -> Data? {
        guard let photoStore,
              let data = try? Data(contentsOf: finalFileURL(
                for: record,
                directory: photoStore.directory.appendingPathComponent("rendered-final", isDirectory: true)))
        else { return nil }
        return data
    }

    /// 全分辨率最终成片：全尺寸解码 → CPU 参考管线（与 F4 冲扫同一纪律，不走 GPU 采样）
    /// → HEIF 原子写盘。命中缓存直接返回；原图永不被覆盖。
    func finalImageData(for record: PhotoRecord) async throws -> Data {
        let directory = try finalDirectory()
        let url = finalFileURL(for: record, directory: directory)
        if let cached = try? Data(contentsOf: url) { return cached }
        guard let photoStore else { throw LibraryError.unavailable }
        return try await Task.detached(priority: .userInitiated) {
            if let cached = try? Data(contentsOf: url) { return cached }   // 双检：并发请求不重复渲染
            let raw = try photoStore.loadData(record)
            let image = try ImageCodec.decode(raw)
            let output: Data
            if let configuration = try FilmPreviewConfiguration.load(id: record.filmSimID) {
                let result = Pipeline.process(image, configuration: configuration)
                output = try ImageCodec.encodeHEIF(result.image)
            } else {
                output = try ImageCodec.encodeHEIF(image)   // 无滤镜：成片为解码重编码的原图
            }
            try PhotoStore.writeWithFullSync(output, to: url)
            try PhotoStore.fullSync(directory: directory)
            return output
        }.value
    }

    /// 换卷后旧成片作废：删除该照片的所有落盘成片（文件名前缀匹配）。
    private func removeFinalFiles(photoID: String) {
        guard let photoStore else { return }
        let dir = photoStore.directory.appendingPathComponent("rendered-final", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names where name.hasPrefix("\(photoID)__") {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    func changeFilm(photoID: String, filmSimID: String?) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        let updated = try await Task.detached(priority: .userInitiated) {
            // 先确认配方可用，再更新数据库；错误选择不能破坏当前显示。
            _ = try FilmPreviewConfiguration.load(id: filmSimID)
            return try photoStore.updateFilmSimulation(photoID: photoID, filmSimID: filmSimID)
        }.value
        removeFinalFiles(photoID: photoID)
        if let index = photos.firstIndex(where: { $0.id == photoID }) {
            photos[index] = updated
        }
    }

    enum LibraryError: LocalizedError {
        case unavailable

        var errorDescription: String? { String(localized: "library.unavailable") }
    }
}
