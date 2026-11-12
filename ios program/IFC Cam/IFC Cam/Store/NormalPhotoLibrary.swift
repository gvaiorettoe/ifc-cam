// 普通模式产品数据入口：原图持久化，胶片选择作为可更换的非破坏性参数。
import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

// ImageIO/Metal thumbnail encoding is synchronous. A dedicated queue keeps it
// off Swift's cooperative worker pool and bounds concurrent full-size buffers.
// https://github.com/dpearson2699/swift-ios-skills/tree/main/skills/photokit
private let normalThumbnailRenderQueue = DispatchQueue(label: "top.ifccam.normal-thumbnails", qos: .utility)

@MainActor
@Observable
final class NormalPhotoLibrary {
    private let photoStore: PhotoStore?
    func liveVideoURL(for record: PhotoRecord) -> URL? {
        photoStore?.liveVideoURL(for: record)
    }
    @ObservationIgnored private var renderedCache: [String: Data] = [:]
    private(set) var photos: [PhotoRecord] = []
    private(set) var recentlyDeletedPhotos: [PhotoRecord] = []
    private(set) var memoryEntriesByPhotoID: [String: [MemoryEntry]] = [:]
    private(set) var errorMessage: String?

    init(directory: URL? = nil) {
        let root = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("normal-captures", isDirectory: true)
        do {
            let store = try PhotoStore(directory: root)
            // 启动对账与到期清理只是收尾：失败留日志、下次启动再试，
            // 不能因此让整个相册在本次启动不可用（快门也会随之禁用）。
            do {
                _ = try store.recover()
            } catch {
                print("[NormalPhotoLibrary] startup recovery failed: \(error)")
            }
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            let expiredIDs = Set(try store.recentlyDeletedPhotos()
                .filter { ($0.deletedAt ?? .distantFuture) <= cutoff }.map(\.id))
            do {
                _ = try store.purgeExpiredDeleted()
            } catch {
                print("[NormalPhotoLibrary] expired-deletion purge failed: \(error)")
            }
            let finalDir = root.appendingPathComponent("rendered-final", isDirectory: true)
            if let names = try? FileManager.default.contentsOfDirectory(atPath: finalDir.path) {
                for name in names where expiredIDs.contains(where: { name.hasPrefix("\($0)__") }) {
                    try? FileManager.default.removeItem(at: finalDir.appendingPathComponent(name))
                }
            }
            photos = try store.allPhotos().reversed()
            recentlyDeletedPhotos = try store.recentlyDeletedPhotos()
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

    /// 半格拼图落库（存储方式·拼图）：拼图为已烘焙成片，filmSimID 保持 nil 避免
    /// 图库二次调色；两张原片不动，拼图可独立删除。takenAt = 落库此刻。
    @discardableResult
    func saveTwinCollage(heicData: Data, width: Int32, height: Int32) async throws -> PhotoRecord {
        guard let photoStore else { throw LibraryError.unavailable }
        let record = try await Task.detached(priority: .userInitiated) {
            try photoStore.savePhoto(
                data: heicData,
                orientation: 1,
                width: width,
                height: height,
                renderEVBias: 0,
                filmSimID: nil,
                liveVideoData: nil,
                location: nil,
                takenAt: .now,
                halfframeGroupID: nil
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

    /// 设置/清除收藏标记并刷新内存列表（图库 ♥，对齐 Web album is_favorite）。
    func setFavorite(photoID: String, _ favorite: Bool) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        let updated = try await Task.detached(priority: .userInitiated) {
            try photoStore.setFavorite(photoID: photoID, favorite)
        }.value
        if let index = photos.firstIndex(where: { $0.id == photoID }) {
            photos[index] = updated
        }
    }

    /// 图库删除：移至最近删除 30 天，原图及实况配对视频保留以供恢复。
    func delete(photoID: String) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        try await Task.detached(priority: .userInitiated) {
            try photoStore.moveToRecentlyDeleted(id: photoID)
        }.value
        renderedCache = renderedCache.filter { !$0.key.hasPrefix("\(photoID)|") }
        photos.removeAll { $0.id == photoID }
        recentlyDeletedPhotos = try photoStore.recentlyDeletedPhotos()
    }

    func restore(photoID: String) async throws {
        try await restore(photoIDs: [photoID])
    }

    /// 最近删除批量恢复（选中恢复 / 全部恢复）：逐张落库后统一刷新列表；
    /// 中途失败也先刷新已恢复的部分再抛错，界面与库保持一致。
    func restore(photoIDs: [String]) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        guard !photoIDs.isEmpty else { return }
        var failure: Error?
        do {
            try await Task.detached(priority: .userInitiated) {
                for id in photoIDs { try photoStore.restoreRecentlyDeleted(id: id) }
            }.value
        } catch {
            failure = error
        }
        photos = try photoStore.allPhotos().reversed()
        recentlyDeletedPhotos = try photoStore.recentlyDeletedPhotos()
        if let failure { throw failure }
    }

    func purgeExpiredDeleted() async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        let expiredIDs = Set(recentlyDeletedPhotos.filter {
            ($0.deletedAt ?? .distantFuture) <= Date().addingTimeInterval(-30 * 24 * 60 * 60)
        }.map(\.id))
        _ = try await Task.detached(priority: .utility) {
            try photoStore.purgeExpiredDeleted()
        }.value
        for id in expiredIDs { removeFinalFiles(photoID: id) }
        recentlyDeletedPhotos = try photoStore.recentlyDeletedPhotos()
    }

    /// 最近删除内的明确永久删除；半格拍摄时「放弃」也用此路径。
    func deletePermanently(photoID: String) async throws {
        try await deletePermanently(photoIDs: [photoID])
    }

    /// 批量永久删除（选中删除 / 全部删除）：记录、原图、实况视频与成片缓存一并移除；
    /// 中途失败时已删除的部分照常从列表移除，再抛错。
    func deletePermanently(photoIDs: [String]) async throws {
        guard let photoStore else { throw LibraryError.unavailable }
        guard !photoIDs.isEmpty else { return }
        let outcome = await Task.detached(priority: .userInitiated) { () -> (deleted: [String], error: Error?) in
            var deleted: [String] = []
            for id in photoIDs {
                do {
                    try photoStore.deletePhoto(id: id)
                    deleted.append(id)
                } catch {
                    return (deleted, error)
                }
            }
            return (deleted, nil)
        }.value
        let deletedIDs = Set(outcome.deleted)
        for id in outcome.deleted {
            removeFinalFiles(photoID: id)
            memoryEntriesByPhotoID.removeValue(forKey: id)
        }
        renderedCache = renderedCache.filter { entry in
            !deletedIDs.contains(where: { entry.key.hasPrefix("\($0)|") })
        }
        photos.removeAll { deletedIDs.contains($0.id) }
        recentlyDeletedPhotos.removeAll { deletedIDs.contains($0.id) }
        if let error = outcome.error { throw error }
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
    /// 已有更大尺寸的已渲染缓存时直接降采样复用（省整条调色管线，同格页预热依赖此路径）。
    func renderedImageData(for record: PhotoRecord, maxPixelSize: Int) async throws -> Data {
        let key = cacheKey(for: record, maxPixelSize: maxPixelSize)
        if let cached = renderedCache[key] { return cached }
        guard let photoStore else { throw LibraryError.unavailable }
        let prefix = "\(record.id)|\(record.filmSimID ?? "none")|"
        if let reuse = renderedCache
            .compactMap({ entry -> (size: Int, data: Data)? in
                guard entry.key.hasPrefix(prefix),
                      let size = Int(entry.key.dropFirst(prefix.count)),
                      size >= maxPixelSize else { return nil }
                return (size, entry.value)
            })
            .min(by: { $0.size < $1.size }) {
            // 取最小可用的大尺寸再降采样，避免从 2400 硬缩 360 的多余解码
            let data = try await Task.detached(priority: .utility) {
                try Self.downscaleHEIF(reuse.data, maxPixelSize: maxPixelSize)
            }.value
            renderedCache[key] = data
            return data
        }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
          normalThumbnailRenderQueue.async {
           do {
            let started = Date()
            let raw = try photoStore.loadData(record)
            let image = try ImageCodec.decodeThumbnail(raw, maxPixelSize: maxPixelSize)
            let decodedAt = Date()
            guard let configuration = try FilmPreviewConfiguration.load(id: record.filmSimID) else {
                continuation.resume(returning: try ImageCodec.encodeHEIF(image))
                return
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
            continuation.resume(returning: output)
           } catch {
            continuation.resume(throwing: error)
           }
          }
        }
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

    /// 已渲染 HEIF 字节 → 目标尺寸 HEIF（ImageIO 降采样，EXIF 转正语义与显示路径一致）。
    private nonisolated static func downscaleHEIF(_ data: Data, maxPixelSize: Int) throws -> Data {
        let cgImage = try ImageCodec.decodeThumbnailCGImage(data, maxPixelSize: maxPixelSize)
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            out as CFMutableData, UTType.heic.identifier as CFString, 1, nil)
        else { throw ImageCodecError.destinationFailed }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageCodecError.encodeFailed }
        return out as Data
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

    /// 全分辨率最终成片：全尺寸解码 → GPU 融合管线（Metal 不可用或光晕配方时回落
    /// CPU 参考管线）→ HEIF 原子写盘。命中缓存直接返回；原图永不被覆盖。
    /// （2026-10-22 起由 CPU 参考直出改为 GPU 融合直出：同一 Configuration，
    /// 数值容差沿用 F2 并由 FastGradeTests 把关；CPU 路径保留为基准/兜底。）
    func finalImageData(for record: PhotoRecord) async throws -> Data {
        let directory = try finalDirectory()
        let url = finalFileURL(for: record, directory: directory)
        if let cached = try? Data(contentsOf: url) { return cached }
        guard let photoStore else { throw LibraryError.unavailable }
        return try await Task.detached(priority: .userInitiated) {
            if let cached = try? Data(contentsOf: url) { return cached }   // 双检：并发请求不重复渲染
            let output: Data = try autoreleasepool {
                let raw = try photoStore.loadData(record)
                if let configuration = try FilmPreviewConfiguration.load(id: record.filmSimID) {
                    if let renderer = MetalGradeRenderer.shared,
                       !configuration.profile.halationEnabled {
                        let decoded = try ImageCodec.decodeRGB8(raw)
                        let result = try FastDevelop.process(
                            width: decoded.width, height: decoded.height, rgb8: decoded.rgb,
                            originalData: raw, configuration: configuration, renderer: renderer)
                        return try ImageCodec.encodeHEIF(
                            rgba8: result.rgba8, width: result.width, height: result.height)
                    }
                    let image = try ImageCodec.decode(raw)
                    let result = Pipeline.process(image, configuration: configuration)
                    return try ImageCodec.encodeHEIF(result.image)
                }
                // 无滤镜：成片为原图转正重编码（不经浮点往返，字节级保真）
                let decoded = try ImageCodec.decodeRGB8(raw)
                var rgba = [UInt8](repeating: 255, count: decoded.width * decoded.height * 4)
                for p in 0..<(decoded.width * decoded.height) {
                    rgba[p * 4] = decoded.rgb[p * 3]
                    rgba[p * 4 + 1] = decoded.rgb[p * 3 + 1]
                    rgba[p * 4 + 2] = decoded.rgb[p * 3 + 2]
                }
                return try ImageCodec.encodeHEIF(
                    rgba8: rgba, width: decoded.width, height: decoded.height)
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
