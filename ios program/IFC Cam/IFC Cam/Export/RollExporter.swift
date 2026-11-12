//
//  RollExporter.swift
//  IFC Cam
//
//  整卷导出到系统相册（待办清单 D7 / 决策 #21 / #30）：
//  - 在系统图库新建以卷名命名的相册，成片按帧序号顺序写入；
//  - 同步命名：rollID ↔ 相册 ID 持久化（ExportAlbumStore sidecar），
//    卷改名后再次导出时重命名原相册，不重复建册；
//  - 资产去重（2026-10-22 接真阻塞项，取代早期「重复导出由用户主导」口径）：
//    帧序号 → 资产 ID/相册 ID 落 sidecar（ExportAssetStore）；重复导出时资产仍在图库
//    则同册跳过（alreadyExportedSeqs）、换册补挂既有资产（不新建），资产被系统侧
//    删除的帧才重新写入；
//  - 失败报数量与帧序号，可只重试失败项；
//  - 决策 #30：仅 developed 卷可导出（拍摄中/冲扫中对导出入口不可见）；
//  - 决策 #21 导出口径：不写入位置信息（默认去精确位置）。
//
//  系统相册删除与 App 删除相互独立：本模块只增不删，App 内删除不触碰相册。
//  测试经 SystemPhotoLibrary 假库断言相册与写入序列，不触达真实 PhotoKit。
//

import Foundation
import Photos

// MARK: - 报告与错误

/// 导出内容来源（W7 导出面板格式版本）：滤镜成片（rendered/）或原图（PhotoStore，导出剥离 GPS）。
enum RollExportSource: String, Sendable, Equatable {
    case rendered
    case original
}

struct RollExportReport: Equatable, Sendable {
    let rollID: Int64
    let albumName: String
    /// 导出内容来源（默认成片；重试沿用同一来源）。
    let source: RollExportSource
    /// 本次覆盖的总帧数（重试时 = 失败项数；含已在相册中跳过的帧）
    let total: Int
    /// 本次实际写入/补挂成功的帧序号
    let succeededSeqs: [Int]
    /// 资产仍在图库且已在目标相册、本次跳过的帧序号（去重命中）
    let alreadyExportedSeqs: [Int]
    let failedSeqs: [Int]

    var isFullSuccess: Bool { failedSeqs.isEmpty && total > 0 }

    init(rollID: Int64, albumName: String, source: RollExportSource = .rendered,
         total: Int, succeededSeqs: [Int], alreadyExportedSeqs: [Int], failedSeqs: [Int]) {
        self.rollID = rollID
        self.albumName = albumName
        self.source = source
        self.total = total
        self.succeededSeqs = succeededSeqs
        self.alreadyExportedSeqs = alreadyExportedSeqs
        self.failedSeqs = failedSeqs
    }
}

enum RollExportError: Error, Equatable {
    case rollNotFound
    /// 决策 #30：拍摄中/冲扫中的卷对所有导出入口不可见。
    case rollNotDeveloped
    case noRenderedFrames
    case permissionDenied
    /// 写入或补挂资产时图库侧失败（占位符缺失、相册不存在等）。
    case writeFailed
    case locationRemovalFailed
}

/// 导出失败中文引导（2026-10-23 架次 3 真机验收：弹层原样展示枚举名 permissionDenied，
/// 不符 D7「权限拒绝中文引导、无假成功」）。文风对齐 CameraController.lastError 的硬编码中文；
/// 五语言本地化列入后续债务。
extension RollExportError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .rollNotFound: "找不到这卷胶卷，可能已被删除。"
        case .rollNotDeveloped: "这卷还没冲扫完成，暂时不能导出。"
        case .noRenderedFrames: "这卷没有可导出的内容。"
        case .permissionDenied: "没有系统相册权限。请在系统设置中允许 IFC Cam 添加照片后重试。"
        case .writeFailed: "写入系统相册失败，请检查相册权限后重试。"
        case .locationRemovalFailed: "无法安全移除照片位置，已取消这张原图的导出。"
        }
    }
}

// MARK: - 系统图库抽象（生产 = PhotoKit，测试 = 内存假库）

protocol SystemPhotoLibrary: Sendable {
    /// 申请「仅添加」授权，返回是否可用。
    func ensureAddPermission() async -> Bool
    /// 按名查找相册（改名或记录丢失时兜底认领）。
    func findAlbumID(named: String) -> String?
    /// 新建相册，返回 localIdentifier。
    func createAlbum(named: String) async throws -> String
    /// 相册当前名（nil = 相册已被用户在系统侧删除）。
    func albumName(id: String) -> String?
    func renameAlbum(id: String, to newName: String) async throws
    /// 把图片文件写入指定相册，返回新资产的 localIdentifier（去重登记用）。
    func addImage(at url: URL, toAlbumID: String) async throws -> String
    /// 资产是否仍在图库（用户可能已在系统侧删除）。
    func assetExists(id: String) -> Bool
    /// 把图库中已存在的资产挂入相册（去重路径：不新建资产）。
    func addExistingAsset(id: String, toAlbumID: String) async throws
    /// 写入标准 Live Photo 成对资源（决策 #32 系统相册轨）；albumID nil = 只进相机胶卷。
    /// 不设 location —— 导出默认去精确位置（决策 #21）。
    func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) async throws
}

/// PhotoKit 实现：PHPhotoLibrary.shared() 薄封装。
/// 不设 PHAssetCreationRequest.location —— 导出默认去精确位置（决策 #21）。
final class PHSystemPhotoLibrary: SystemPhotoLibrary {

    /// PhotoKit 变更一律走异步 API（2026-10-23 架次 3 真机验收：iOS 27 上
    /// performChangesAndWait 无论主线程还是后台线程都在建册处崩溃，疑平台回归；
    /// performChanges(_:completionHandler:) 为系统推荐路径，天然不占主线程）。
    private func performChanges(_ changes: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(changes) { success, error in
                if let error {
                    cont.resume(throwing: error)
                } else if success {
                    cont.resume()
                } else {
                    cont.resume(throwing: RollExportError.writeFailed)
                }
            }
        }
    }

    func ensureAddPermission() async -> Bool {
        // 2026-10-23 架次 3 真机验收：仅添加（addOnly）权限下建系统相册会被 TCC 直接
        // 杀死进程（无异常无崩溃报告，createAlbum 处 SIGKILL）；且去重/认领/改名所需的
        // 读取（fetchAssets/fetchAssetCollections）在仅添加下恒返回空。整卷导出因此按
        // 读取+写入（readWrite）申请，拒绝/有限访问都有明确降级与中文引导。
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return granted == .authorized || granted == .limited
        default:
            return false
        }
    }

    func findAlbumID(named: String) -> String? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle = %@", named)
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
        return result.firstObject?.localIdentifier
    }

    func createAlbum(named: String) async throws -> String {
        #if DEBUG
        exportTrace("createAlbum begin name=\(named)")
        #endif
        var placeholderID: String?
        try await performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: named)
            placeholderID = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        #if DEBUG
        exportTrace("createAlbum end id=\(placeholderID ?? "nil")")
        #endif
        guard let placeholderID else { throw RollExportError.writeFailed }
        return placeholderID
    }

    func albumName(id: String) -> String? {
        let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
        return result.firstObject?.localizedTitle
    }

    func renameAlbum(id: String, to newName: String) async throws {
        let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
        guard let album = result.firstObject,
              let request = PHAssetCollectionChangeRequest(for: album) else { return }
        try await performChanges {
            request.title = newName
        }
    }

    @discardableResult
    func addImage(at url: URL, toAlbumID: String) async throws -> String {
        let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [toAlbumID], options: nil)
        guard let album = result.firstObject else { throw RollExportError.writeFailed }
        var assetID: String?
        try await performChanges {
            guard let assetRequest = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url),
                  let albumRequest = PHAssetCollectionChangeRequest(for: album),
                  let placeholder = assetRequest.placeholderForCreatedAsset else { return }
            // 不设置 assetRequest.location：导出默认去精确位置
            albumRequest.addAssets([placeholder] as NSArray)
            assetID = placeholder.localIdentifier
        }
        guard let assetID else { throw RollExportError.writeFailed }
        return assetID
    }

    func assetExists(id: String) -> Bool {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject != nil
    }

    func addExistingAsset(id: String, toAlbumID: String) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        let albums = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [toAlbumID], options: nil)
        guard let asset = assets.firstObject,
              let album = albums.firstObject,
              let albumRequest = PHAssetCollectionChangeRequest(for: album)
        else { throw RollExportError.writeFailed }
        try await performChanges {
            albumRequest.addAssets([asset] as NSArray)
        }
    }

    func addLivePhoto(photoURL: URL, videoURL: URL, toAlbumID: String?) async throws {
        try await performChanges {
            let request = PHAssetCreationRequest.forAsset()
            // 标准 Live Photo 成对资源：照片 + pairedVideo；不设 location（决策 #21）
            request.addResource(with: .photo, fileURL: photoURL, options: nil)
            request.addResource(with: .pairedVideo, fileURL: videoURL, options: nil)
            guard let toAlbumID,
                  let album = PHAssetCollection.fetchAssetCollections(
                    withLocalIdentifiers: [toAlbumID], options: nil).firstObject,
                  let albumRequest = PHAssetCollectionChangeRequest(for: album),
                  let placeholder = request.placeholderForCreatedAsset else { return }
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }
}

// MARK: - 相册映射持久化（sidecar JSON，原子写入）

#if DEBUG
/// 真机导出崩溃定位（2026-10-23 架次3）：逐行落盘关键步骤，崩溃后拉取见最后完成步。
/// DEBUG 专用；Release 编译为空。
func exportTrace(_ msg: String) {
    let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("export-trace.log")
    let line = "\(Date().timeIntervalSince1970) \(msg)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// NSException 全局捕获（PhotoKit 崩溃是 ObjC 异常，Swift catch 不到）：
/// 崩溃前把异常名/原因/栈顶追加进 export-trace.log。DEBUG 专用。
let installExportExceptionHandlerOnce: Void = {
    NSSetUncaughtExceptionHandler { exception in
        let text = "\nEXCEPTION \(exception.name.rawValue): \(exception.reason ?? "")\n"
            + exception.callStackSymbols.prefix(25).joined(separator: "\n") + "\n"
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("export-trace.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}()
#endif

struct ExportAlbumStore: Sendable {
    struct Record: Codable, Equatable, Sendable {
        let albumID: String
        var albumName: String
    }

    private let fileURL: URL

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("export-albums.json")
    }

    func record(for rollID: Int64) -> Record? {
        all()[String(rollID)]
    }

    func set(_ record: Record, for rollID: Int64) {
        var map = all()
        map[String(rollID)] = record
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private func all() -> [String: Record] {
        guard let data = try? Data(contentsOf: fileURL),
              let map = try? JSONDecoder().decode([String: Record].self, from: data)
        else { return [:] }
        return map
    }
}

// MARK: - 导出资产登记（去重 sidecar：rollID → seq → 资产/相册 ID，原子写入）

struct ExportAssetStore: Sendable {
    struct AssetRef: Codable, Equatable, Sendable {
        let assetID: String
        /// 导出时所在相册：重复导出同册 → 跳过；相册被系统侧删除重建 → 补挂不新建。
        let albumID: String
    }

    private let fileURL: URL

    /// fileName 区分导出来源（成片 / 原图各自登记，互不误判去重）。
    init(directory: URL, fileName: String = "export-assets.json") {
        fileURL = directory.appendingPathComponent(fileName)
    }

    func ref(forRoll rollID: Int64, seq: Int) -> AssetRef? {
        all()[String(rollID)]?[String(seq)]
    }

    func set(_ ref: AssetRef, forRoll rollID: Int64, seq: Int) {
        var map = all()
        var perRoll = map[String(rollID)] ?? [:]
        perRoll[String(seq)] = ref
        map[String(rollID)] = perRoll
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private func all() -> [String: [String: AssetRef]] {
        guard let data = try? Data(contentsOf: fileURL),
              let map = try? JSONDecoder().decode([String: [String: AssetRef]].self, from: data)
        else { return [:] }
        return map
    }
}

// MARK: - 导出器

@MainActor
@Observable
final class RollExporter {
    private(set) var isExporting = false
    private(set) var lastReport: RollExportReport?
    private(set) var lastError: String?

    private let rollStore: RollStore
    private let library: any SystemPhotoLibrary
    private let albumStore: ExportAlbumStore
    private let assetStore: ExportAssetStore
    /// 原图导出登记（与成片登记分开，同一帧两种来源各自去重）。
    private let originalAssetStore: ExportAssetStore
    /// 原图来源需要 PhotoStore（剥离 GPS 后写临时副本导出；存储原图永不动）。
    private let photoStore: PhotoStore?
    /// 导出临时文件目录（原图剥定位副本；写完即删）。
    private let tempDirectory: URL

    init(rollStore: RollStore, library: any SystemPhotoLibrary, albumStoreDirectory: URL,
         photoStore: PhotoStore? = nil) {
        self.rollStore = rollStore
        self.library = library
        self.albumStore = ExportAlbumStore(directory: albumStoreDirectory)
        self.assetStore = ExportAssetStore(directory: albumStoreDirectory)
        self.originalAssetStore = ExportAssetStore(
            directory: albumStoreDirectory, fileName: "export-assets-original.json")
        self.photoStore = photoStore
        self.tempDirectory = albumStoreDirectory.appendingPathComponent("export-tmp", isDirectory: true)
    }

    /// 整卷导出；onlySeqs 非 nil 时只导出指定帧序号（失败重试）。
    /// source = .rendered 滤镜成片（默认）/ .original 原图（导出副本剥离 GPS，决策 #21/W6）。
    /// 去重口径：有登记且资产仍在图库的帧不重复写入（同册跳过 / 换册补挂）。
    @discardableResult
    func export(rollID: Int64, onlySeqs: Set<Int>? = nil,
                source: RollExportSource = .rendered) async throws -> RollExportReport {
        guard let roll = try rollStore.roll(rollID) else { throw RollExportError.rollNotFound }
        guard roll.status == "developed" else { throw RollExportError.rollNotDeveloped }
        var frames = try rollStore.frames(rollID: rollID)
            .filter { ["rendered", "degraded"].contains($0.renderStatus) && $0.renderedPath != nil }
            .sorted { $0.seq < $1.seq }
        if source == .original {
            frames = frames.filter { $0.photoID != nil }
        }
        if let onlySeqs {
            frames = frames.filter { onlySeqs.contains($0.seq) }
        }
        guard !frames.isEmpty else { throw RollExportError.noRenderedFrames }
        #if DEBUG
        _ = installExportExceptionHandlerOnce
        exportTrace("export begin roll=\(rollID) source=\(source) frames=\(frames.count)")
        #endif
        guard await library.ensureAddPermission() else { throw RollExportError.permissionDenied }
        #if DEBUG
        exportTrace("export permission ok")
        #endif

        isExporting = true
        defer { isExporting = false }

        let albumID = try await resolveAlbumID(roll: roll)
        #if DEBUG
        exportTrace("export roll=\(rollID) source=\(source) albumID=\(albumID) frames=\(frames.count)")
        #endif
        let assets = source == .original ? originalAssetStore : assetStore
        var succeeded: [Int] = []
        var alreadyExported: [Int] = []
        var failed: [Int] = []
        for frame in frames {
            // 去重：本帧（本来源）有登记且资产仍在图库
            if let ref = assets.ref(forRoll: rollID, seq: frame.seq),
               library.assetExists(id: ref.assetID) {
                if ref.albumID == albumID {
                    alreadyExported.append(frame.seq)
                } else {
                    // 相册被系统侧删除后重建：把既有资产挂入新册，不新建资产
                    do {
                        try await library.addExistingAsset(id: ref.assetID, toAlbumID: albumID)
                        assets.set(.init(assetID: ref.assetID, albumID: albumID),
                                   forRoll: rollID, seq: frame.seq)
                        succeeded.append(frame.seq)
                    } catch {
                        failed.append(frame.seq)
                    }
                }
                continue
            }
            do {
                #if DEBUG
                exportTrace("frame seq=\(frame.seq) addFrame begin")
                #endif
                let assetID = try await addFrame(frame, source: source, toAlbumID: albumID)
                #if DEBUG
                exportTrace("frame seq=\(frame.seq) addFrame ok asset=\(assetID)")
                #endif
                assets.set(.init(assetID: assetID, albumID: albumID),
                           forRoll: rollID, seq: frame.seq)
                succeeded.append(frame.seq)
            } catch {
                failed.append(frame.seq)
            }
        }
        let report = RollExportReport(
            rollID: rollID, albumName: roll.name, source: source,
            total: frames.count, succeededSeqs: succeeded,
            alreadyExportedSeqs: alreadyExported, failedSeqs: failed
        )
        lastReport = report
        return report
    }

    /// 只重试上一次报告的失败项（沿用同一来源）。
    @discardableResult
    func retryFailed(of report: RollExportReport) async throws -> RollExportReport {
        try await export(rollID: report.rollID, onlySeqs: Set(report.failedSeqs), source: report.source)
    }

    /// 实况双轨·系统相册轨（决策 #2/#32）：本卷全部实况帧以标准 Live Photo 成对资源
    /// 写入卷同名相册（照片用成片文件；不设 location——导出默认去精确位置）。
    /// 返回逐帧报告（成功/失败序号），无实况内容抛 noRenderedFrames。
    @discardableResult
    func exportLivePhotos(rollID: Int64) async throws -> RollExportReport {
        guard let roll = try rollStore.roll(rollID) else { throw RollExportError.rollNotFound }
        guard roll.status == "developed" else { throw RollExportError.rollNotDeveloped }
        guard let photoStore else { throw RollExportError.noRenderedFrames }
        let frames = try rollStore.frames(rollID: rollID)
            .filter { ["rendered", "degraded"].contains($0.renderStatus) && $0.renderedPath != nil && $0.photoID != nil }
            .sorted { $0.seq < $1.seq }
        let liveFrames = frames.filter { frame in
            guard let photoID = frame.photoID,
                  let record = try? photoStore.photo(id: photoID) else { return false }
            return record.liveVideoName != nil
        }
        guard !liveFrames.isEmpty else { throw RollExportError.noRenderedFrames }
        guard await library.ensureAddPermission() else { throw RollExportError.permissionDenied }

        isExporting = true
        defer { isExporting = false }
        let albumID = try await resolveAlbumID(roll: roll)
        var succeeded: [Int] = []
        var failed: [Int] = []
        for frame in liveFrames {
            guard let name = frame.renderedPath,
                  let photoID = frame.photoID,
                  let record = try? photoStore.photo(id: photoID),
                  let videoURL = photoStore.liveVideoURL(for: record) else { continue }
            let photoURL = rollStore.renderedDirectory.appendingPathComponent(name)
            do {
                try await library.addLivePhoto(photoURL: photoURL, videoURL: videoURL, toAlbumID: albumID)
                succeeded.append(frame.seq)
            } catch {
                failed.append(frame.seq)
            }
        }
        return RollExportReport(
            rollID: rollID, albumName: roll.name,
            total: liveFrames.count, succeededSeqs: succeeded,
            alreadyExportedSeqs: [], failedSeqs: failed
        )
    }

    /// 单帧写入：成片直接取 rendered/ 文件；原图经 PhotoStore 剥 GPS 写临时副本。
    private func addFrame(_ frame: Frame, source: RollExportSource, toAlbumID: String) async throws -> String {
        switch source {
        case .rendered:
            guard let name = frame.renderedPath else { throw RollExportError.noRenderedFrames }
            let url = rollStore.renderedDirectory.appendingPathComponent(name)
            #if DEBUG
            exportTrace("rendered url=\(url.path) exists=\(FileManager.default.fileExists(atPath: url.path))")
            #endif
            return try await library.addImage(at: url, toAlbumID: toAlbumID)
        case .original:
            guard let photoStore, let photoID = frame.photoID,
                  let record = try photoStore.photo(id: photoID) else {
                throw RollExportError.noRenderedFrames
            }
            let raw = try photoStore.loadData(record)
            // 导出边界剥离坐标（W6/决策 #21）；原图字节不动
            // Fail closed: never export source bytes when metadata removal fails.
            // ImageIO round-trip pattern: https://github.com/Ikteder/ExifVeil
            guard let stripped = PhotoGeotag.strippingLocation(from: raw),
                  PhotoGeotag.gpsDictionary(in: stripped) == nil else {
                throw RollExportError.locationRemovalFailed
            }
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            let tempURL = tempDirectory.appendingPathComponent(
                "original-\(photoID).\((record.fileName as NSString).pathExtension)")
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try stripped.write(to: tempURL, options: .atomic)
            return try await library.addImage(at: tempURL, toAlbumID: toAlbumID)
        }
    }

    /// 相册解析：记录命中且相册仍在 → 同步命名；否则按名认领；再否则新建。
    private func resolveAlbumID(roll: Roll) async throws -> String {
        #if DEBUG
        exportTrace("resolveAlbumID begin roll=\(roll.id ?? -1)")
        #endif
        guard let rollID = roll.id else { throw RollExportError.rollNotFound }
        if let record = albumStore.record(for: rollID),
           let currentName = library.albumName(id: record.albumID) {
            if currentName != roll.name {
                try await library.renameAlbum(id: record.albumID, to: roll.name)
                albumStore.set(.init(albumID: record.albumID, albumName: roll.name), for: rollID)
            }
            return record.albumID
        }
        #if DEBUG
        exportTrace("resolveAlbumID findAlbum named=\(roll.name)")
        #endif
        if let existing = library.findAlbumID(named: roll.name) {
            albumStore.set(.init(albumID: existing, albumName: roll.name), for: rollID)
            return existing
        }
        let created = try await library.createAlbum(named: roll.name)
        albumStore.set(.init(albumID: created, albumName: roll.name), for: rollID)
        return created
    }
}
