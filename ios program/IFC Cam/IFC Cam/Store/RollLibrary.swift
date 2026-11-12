//
//  RollLibrary.swift
//  IFC Cam
//
//  卷库会话层（任务 A）：视图与生产持久层之间的唯一入口。
//  持有生产 RollStore（Documents/rolls）+ PhotoStore（Documents/photos）+ DevelopCenter，
//  向视图暴露胶卷列表（胶卷册三标签）、在拍卷、按 seq 分组的画格（半格 A/B 成对），
//  以及装卷 / 拍摄落库 / 过片 / 切画幅 / 旁注 / 封卷冲扫等动作。
//  状态机规则逐条复刻 MockRoll（对齐 Web app/rolls/machine.py 与设计文档 §5.2/§5.3、
//  决策 #29）：full/twin、先 A 后 B、未过片禁拍、满卷判定 currentSeq > capacity。
//  冲扫进度经 DevelopCenter 泵状态轮询（500ms）回填缓存，架徽标/进度条随之刷新。
//

import Foundation
import GRDB

/// 一个画格的展示单元：整格只有 A；半格 A/B 共用一格（决策 #29）。
struct RollDisplayFrame: Identifiable, Sendable {
    let seq: Int
    let a: Frame?
    let b: Frame?

    var id: Int { seq }
    var hasPhoto: Bool { a?.photoID != nil || b?.photoID != nil }
}

/// Roll 记录的视图语义便捷访问（状态机口径与 MockRoll 一致）。
extension Roll {
    /// 记录来自 SQLite 必有自增主键；缺失即数据装配错误。
    var requireID: Int64 { id! }

    var rollStatus: RollStatus { RollStatus(rawValue: status) ?? .shooting }
    var filmFormat: FilmFormat { FilmFormat(rawValue: halfMode) ?? .full }
    var isPendingAdvance: Bool { pendingAdvance != 0 }

    /// 满卷判定对齐 Web：`current_seq > capacity`。
    var isFull: Bool { currentSeq > capacity }
    /// 计数器格号，满卷后钳制在 capacity。
    var displaySeq: Int { min(currentSeq, capacity) }
    /// 计数器格位后缀：仅半格 B 显示「·B」。
    var slotSuffix: String { currentSlot == "B" ? "·B" : "" }
    /// 本卷照片总容量（张）：半格一格两张。
    var photoCapacity: Int { capacity * (halfMode == "twin" ? 2 : 1) }
}

extension ShelfScope {
    /// 真实卷记录的归口（kind/status 取值对齐 Web）。
    func contains(kind: String, status: String) -> Bool {
        switch self {
        case .shooting: return kind == "shot" && status == "shooting"
        case .developed: return kind == "shot" && status != "shooting" && status != "rewound"
        case .imported: return kind == "imported"
        }
    }
}

@MainActor
@Observable
final class RollLibrary {

    let rollStore: RollStore
    let photoStore: PhotoStore
    /// 冲扫中枢（nil 仅存在于预览/纯状态机测试：封卷动作退化为不写任务）。
    let developCenter: DevelopCenter?
    /// 导入引擎（草稿暂存 + 可读后封卷；nil 时导入入口隐藏——仅兜底装配）。
    let importEngine: ImportEngine?

    /// 卷列表缓存（最新在前，对齐 mock 的 insert(at: 0) 语义）。
    private(set) var rolls: [Roll] = []
    /// 各卷最新冲扫任务（冲扫进度展示用），键为 rollID。
    private(set) var latestTasks: [Int64: DevelopTask] = [:]
    /// 画格缓存：仅在本库动作或显式刷新时失效重写（画格序永不重排）。
    private(set) var framesCache: [Int64: [Frame]] = [:]

    private var watchTask: Task<Void, Never>?
    private var refreshVersion = 0

    init(rollStore: RollStore, photoStore: PhotoStore, developCenter: DevelopCenter?,
         importEngine: ImportEngine? = nil) {
        self.rollStore = rollStore
        self.photoStore = photoStore
        self.developCenter = developCenter
        self.importEngine = importEngine
        refresh()
        startWatchingDevelop()
    }

    // MARK: - 生产装配

    /// 生产库对：Documents/rolls + Documents/photos（与 DevelopCenter.production 同一口径）。
    static func makeProductionStores() -> (rollStore: RollStore, photoStore: PhotoStore)? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let rollStore = try? RollStore(directory: docs.appendingPathComponent("rolls", isDirectory: true)),
              let photoStore = try? PhotoStore(directory: docs.appendingPathComponent("photos", isDirectory: true))
        else { return nil }
        return (rollStore, photoStore)
    }

    /// 生产装配：生产库 + 冲扫中枢（启动即建，一次持有）。
    static func production() -> RollLibrary? {
        guard let stores = makeProductionStores() else { return nil }
        // Reconcile unfinished photo writes before loading frames or starting the pump.
        // PhotoStore recovery follows the same startup discipline as the normal library.
        // https://github.com/groue/GRDB.swift
        do { _ = try stores.photoStore.recover() }
        catch { print("[RollLibrary] photo recovery failed: \(error)") }
        return RollLibrary(
            rollStore: stores.rollStore,
            photoStore: stores.photoStore,
            developCenter: .production(rollStore: stores.rollStore, photoStore: stores.photoStore),
            importEngine: ImportEngine.production()
        )
    }

    /// 兜底装配（生产目录不可用时落到临时目录，保证界面可用；数据不跨启动保留）。
    static func fallback() -> RollLibrary {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-fallback-\(UUID().uuidString)", isDirectory: true)
        // 临时目录几乎不会失败；失败时无界面可用数据层，直接暴露装配错误
        let rollStore = try! RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let photoStore = try! PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let importEngine = try? ImportEngine(directory: root.appendingPathComponent("imports", isDirectory: true))
        return RollLibrary(rollStore: rollStore, photoStore: photoStore, developCenter: nil,
                           importEngine: importEngine)
    }

    // MARK: - 查询

    func roll(_ id: Int64) -> Roll? {
        rolls.first { $0.id == id }
    }

    /// 当前拍摄中的卷（同一时间只有一卷在拍，对齐 Web 行为）。
    var activeRoll: Roll? {
        rolls.first { $0.status == "shooting" && $0.kind == "shot" }
    }

    func rolls(matching query: String, in scope: ShelfScope) -> [Roll] {
        let scoped = rolls.filter { scope.contains(kind: $0.kind, status: $0.status) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scoped }
        return scoped.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || stock(for: $0).displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// 拍摄调色卷与真实导入卷共用型号解析；未知 filmID 用中性回退。
    func stock(for roll: Roll) -> FilmStock {
        if let filmID = roll.filmID,
           let stock = (FilmStock.allStocks + FilmStock.importStocks).first(where: { $0.id == filmID }) {
            return stock
        }
        return FilmStock(
            id: roll.filmID ?? "unknown",
            displayName: roll.name,
            iso: 400,
            descriptionKey: "stock.nuanyang400.desc",
            hue: 0.1
        )
    }

    /// 画格（seq, half_slot 排序；缓存，仅本库动作后重写）。
    func frames(rollID: Int64) -> [Frame] {
        if let cached = framesCache[rollID] { return cached }
        let frames = (try? rollStore.frames(rollID: rollID)) ?? []
        framesCache[rollID] = frames
        return frames
    }

    /// 已曝光画格按 seq 分组（A/B 成对）；未拍的尾格不产生记录，天然不展示。
    func displayFrames(rollID: Int64) -> [RollDisplayFrame] {
        var grouped: [Int: (a: Frame?, b: Frame?)] = [:]
        for frame in frames(rollID: rollID) {
            var pair = grouped[frame.seq] ?? (nil, nil)
            if frame.halfSlot == "B" { pair.b = frame } else { pair.a = frame }
            grouped[frame.seq] = pair
        }
        return grouped.keys.sorted().map { seq in
            let pair = grouped[seq]!
            return RollDisplayFrame(seq: seq, a: pair.a, b: pair.b)
        }
    }

    /// 封卷确认用统计：只有 A 没有 B 的半格数（提前封卷时 B 留白）。
    func blankHalfCount(rollID: Int64) -> Int {
        displayFrames(rollID: rollID).filter { $0.a?.photoID != nil && $0.b?.photoID == nil && $0.a?.halfType == "twin" }.count
    }

    /// 封卷确认用统计：可写旁注但还没写的画格数（口径同 MockRoll：所有已拍 A 格）。
    func unwrittenNoteCount(rollID: Int64) -> Int {
        frames(rollID: rollID).filter {
            $0.halfSlot != "B" && $0.photoID != nil && $0.noteStatus == "blank"
        }.count
    }

    /// 冲扫进度 0...1（无任务记录时 nil）。
    func developFraction(rollID: Int64) -> Double? {
        guard let task = latestTasks[rollID], task.total > 0 else { return nil }
        return Double(task.doneCount + task.failedCount) / Double(task.total)
    }

    /// 全量重读卷与任务（冲扫泵状态变化、页面出现时调用；画格缓存不动）。
    /// 相同记录不重复写入 Observable 状态，避免 500ms 轮询触发整页无效重绘。
    func refresh() {
        refreshVersion += 1
        let latestRolls = (try? rollStore.listRollsForShelf()) ?? []
        var tasks: [Int64: DevelopTask] = [:]
        for roll in latestRolls {
            guard let id = roll.id,
                  let task = try? rollStore.latestDevelopTask(rollID: id) else { continue }
            tasks[id] = task
        }
        applyDevelopSnapshot(rolls: latestRolls, tasks: tasks)
    }

    private func applyDevelopSnapshot(rolls latestRolls: [Roll], tasks: [Int64: DevelopTask]) {
        if rolls != latestRolls { rolls = latestRolls }
        if latestTasks != tasks { latestTasks = tasks }
    }

    /// 重读单卷画格（封卷/冲扫收尾等外部变更后调用）。
    func reloadFrames(rollID: Int64) {
        framesCache[rollID] = (try? rollStore.frames(rollID: rollID)) ?? []
    }

    /// 把一卷移到当前分类的指定格位；其他分类的相对顺序保持不变。
    @discardableResult
    func moveRoll(rollID: Int64, to destination: Int, in scope: ShelfScope) throws -> Bool {
        let scoped = rolls(matching: "", in: scope)
        guard let source = scoped.firstIndex(where: { $0.id == rollID }) else { return false }
        let target = max(0, min(destination, scoped.count - 1))
        guard source != target else { return false }

        var reordered = scoped
        let moving = reordered.remove(at: source)
        reordered.insert(moving, at: min(target, reordered.count))
        var global = rolls
        let scopePositions = rolls.indices.filter {
            scope.contains(kind: rolls[$0].kind, status: rolls[$0].status)
        }
        guard scopePositions.count == reordered.count else { return false }
        for (position, replacement) in zip(scopePositions, reordered) {
            global[position] = replacement
        }
        try rollStore.updateShelfOrder(orderedRollIDs: global.map(\.requireID))
        refresh()
        return true
    }

    // MARK: - 装卷

    /// 装入相机：开拍新卷（对齐 Web POST /rolls；卷名随记录持久化，卷名原创不译）。
    @discardableResult
    func loadFilm(_ film: FilmStock, format: FilmFormat, capacity: Int = 36) throws -> Roll {
        let id = try rollStore.insertRoll(Roll(
            name: film.displayName,
            filmID: film.id,
            capacity: capacity,
            halfMode: format.rawValue
        ))
        refresh()
        return roll(id)!
    }

    /// 仅完全未曝光的卷可回卷；保留卷身份、画幅与一次性漏光判定。
    @discardableResult
    func rewindEmptyRoll(rollID: Int64) throws -> Roll {
        guard var roll = roll(rollID), roll.status == "shooting", roll.shotCount == 0 else {
            throw RollError.sealed
        }
        roll.status = "rewound"
        if !roll.hasRewound {
            roll.hasRewound = true
            if Int.random(in: 0..<100) < 15 {
                roll.lightLeakSeq = Int.random(in: 1...max(1, min(3, roll.capacity)))
            }
        }
        try rollStore.updateRoll(roll)
        refresh()
        return roll
    }

    var rewoundRolls: [Roll] { rolls.filter { $0.status == "rewound" && $0.kind == "shot" } }

    @discardableResult
    func reloadRewoundRoll(rollID: Int64) throws -> Roll {
        guard var roll = roll(rollID), roll.status == "rewound" else { throw RollError.sealed }
        roll.status = "shooting"
        try rollStore.updateRoll(roll)
        refresh()
        return roll
    }

    // MARK: - 整卷删除（胶卷架长按/左滑删除，2026-10-26 用户要求）

    /// 删除整卷：卷行/画格/冲洗任务同一事务删除，随后清理成片与原图文件。
    /// 冲扫中的卷不可删（任务在跑，避免泵读到悬空记录）。
    func deleteRoll(rollID: Int64) throws {
        guard let roll = roll(rollID), roll.status != "developing" else {
            throw RollError.deletingDeveloping
        }
        let cleanup = try rollStore.deleteRoll(rollID: rollID)
        for name in cleanup.renderedNames {
            rollStore.deleteRendered(name)
        }
        for photoID in cleanup.photoIDs {
            // 个别文件删除失败由 PhotoStore.recover() 启动时清孤儿
            try? photoStore.deletePhoto(id: photoID)
        }
        framesCache.removeValue(forKey: rollID)
        latestTasks.removeValue(forKey: rollID)
        refresh()
    }

    // MARK: - 拍摄 / 过片（§5.2 时序；规则复刻 MockRoll）

    /// 快门落库：原图经 PhotoStore 可靠保存 → 帧 + 卷计数单事务提交。
    /// 原图落盘后帧事务失败的窗口由 PhotoStore.recover() 在下次启动对账。
    /// 免过片模式（设置开关）由调用层先 advance 再调用本方法，不进入本方法。
    @discardableResult
    func recordShot(rollID: Int64, photo: CapturedPhoto, location: LocationFix? = nil) throws -> Frame {
        let frameID = try Self.insertShot(rollStore: rollStore, photoStore: photoStore,
                                          rollID: rollID, photo: photo, location: location)
        reloadFrames(rollID: rollID)
        refresh()
        return try rollStore.frame(frameID)!
    }

    /// File writes and hashing run off the UI actor; cache publication stays on it.
    func recordShotAsync(rollID: Int64, photo: CapturedPhoto, location: LocationFix? = nil) async throws -> Frame {
        let rollStore = self.rollStore
        let photoStore = self.photoStore
        let frameID = try await Task.detached(priority: .userInitiated) {
            try Self.insertShot(rollStore: rollStore, photoStore: photoStore,
                                rollID: rollID, photo: photo, location: location)
        }.value
        reloadFrames(rollID: rollID)
        refresh()
        return try rollStore.frame(frameID)!
    }

    /// 原图可靠落库后再安排拍后预渲染，不影响拍摄中的卷状态。
    func schedulePreRender(frameID: Int64) {
        developCenter?.schedulePreRender(frameID: frameID)
    }

    /// 拍摄落库核心（nonisolated：夹具种子与本库动作共用，规则与 MockRoll.shoot 逐条一致）。
    @discardableResult
    nonisolated static func insertShot(
        rollStore: RollStore,
        photoStore: PhotoStore,
        rollID: Int64,
        photo: CapturedPhoto,
        location: LocationFix? = nil
    ) throws -> Int64 {
        guard let roll = try rollStore.roll(rollID) else {
            throw RollError.sealed
        }
        guard roll.status == "shooting" else { throw RollError.sealed }
        guard roll.pendingAdvance == 0 else { throw RollError.pendingAdvance }
        guard roll.currentSeq <= roll.capacity else { throw RollError.full }

        let record = try photoStore.savePhoto(
            data: photo.data,
            orientation: photo.orientation,
            width: photo.width,
            height: photo.height,
            liveVideoData: photo.livePhotoMovieData,
            location: location,
            takenAt: .now   // 本机拍摄：拍摄即落库，拍摄时间 = 此刻（W6）
        )
        var frame = Frame(
            rollID: rollID,
            seq: roll.currentSeq,
            photoID: record.id,
            halfType: roll.halfMode,
            halfSlot: roll.currentSlot,
            ev: 0  // 拍摄期 EV 由硬件承载（计划 F3），软件渲染不二次补偿
        )
        return try rollStore.dbPool.write { db in
            try frame.insert(db)
            if frame.id == nil { frame.id = db.lastInsertedRowID }
            var updated = roll
            updated.shotCount += 1
            updated.pendingAdvance = 1
            try updated.update(db)
            guard let id = frame.id else { throw RollStoreError.insertNoID("frames") }
            return id
        }
    }

    /// 过片。135画幅=整格；半格 12A→12B、12B→13A 各为半格行程。
    @discardableResult
    func advance(rollID: Int64) throws -> AdvanceTravel {
        guard let roll = roll(rollID) else { throw RollError.noPendingAdvance }
        guard roll.status == "shooting" else { throw RollError.sealed }
        guard roll.isPendingAdvance else { throw RollError.noPendingAdvance }
        var updated = roll
        let travel: AdvanceTravel
        if roll.halfMode == "twin", roll.currentSlot == "A" {
            travel = .half
            updated.currentSlot = "B"
        } else if roll.halfMode == "twin" {
            travel = .half
            updated.currentSeq += 1
            updated.currentSlot = "A"
        } else {
            travel = .full
            updated.currentSeq += 1
            updated.currentSlot = "A"
        }
        updated.pendingAdvance = 0
        try rollStore.updateRoll(updated)
        // The write is complete; update only this roll. A full shelf/task reload on
        // the main actor made the lever wait for unrelated SQLite reads.
        // GRDB's persisted record remains the source of truth for later refreshes.
        // https://github.com/groue/GRDB.swift
        if let index = rolls.firstIndex(where: { $0.id == rollID }) {
            rolls[index] = updated
        }
        return travel
    }

    /// 拍摄中切换画幅：仅允许在完整画格之间（未过片且不在半格 B 格）（§5.3）。
    func setFormat(rollID: Int64, _ newFormat: FilmFormat) throws {
        guard let roll = roll(rollID) else { return }
        guard roll.status == "shooting" else { throw RollError.sealed }
        if roll.isPendingAdvance { throw RollError.pendingAdvance }
        if roll.currentSlot == "B" { throw RollError.slotBPending }
        var updated = roll
        updated.halfMode = newFormat.rawValue
        try rollStore.updateRoll(updated)
        refresh()
    }

    // MARK: - 旁注 / 档案备注（决策 #29：A/B 共用一条存于 A，封卷后只追加不改原文）

    /// 封卷前写/改画格旁注（半格 B 不拥有独立文字；空串清除）。
    func writeNote(rollID: Int64, seq: Int, text: String) throws {
        guard let roll = roll(rollID) else { return }
        guard roll.status == "shooting" else { throw RollError.sealed }
        guard let frameA = frames(rollID: rollID).first(where: { $0.seq == seq && $0.halfSlot != "B" }),
              let frameID = frameA.id else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try rollStore.writeNote(frameID: frameID, text: clean)
        reloadFrames(rollID: rollID)
    }

    /// 封卷后追加档案备注：写 archive_note，原 note 与成片不动。
    func appendArchiveNote(rollID: Int64, seq: Int, text: String) throws {
        guard let roll = roll(rollID) else { return }
        guard roll.status != "shooting" else { throw RollError.notSealed }
        guard let frameA = frames(rollID: rollID).first(where: { $0.seq == seq && $0.halfSlot != "B" }),
              let frameID = frameA.id else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        try rollStore.appendArchiveNote(frameID: frameID, text: clean)
        reloadFrames(rollID: rollID)
    }

    @discardableResult
    func updateImportedArchive(rollID: Int64, name: String, metadata: ImportArchiveMetadata) throws -> Roll {
        guard var updated = roll(rollID), updated.kind == "imported" else { throw RollError.notImported }
        guard metadata.hasValidDateRange else { throw ImportEngineError.invalidDateRange }
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedName.isEmpty { updated.name = cleanedName }
        let text: (String) -> String? = { value in
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
        updated.filmID = metadata.stock?.id
        updated.filmStock = metadata.stock?.stock.displayName
        updated.filmInfo = text(metadata.filmInfo)
        updated.format = metadata.frameSize.rawValue
        updated.camera = text(metadata.camera)
        updated.shootStartedAt = metadata.shootStartedAt
        updated.shootEndedAt = metadata.shootEndedAt
        updated.lens = text(metadata.lens)
        updated.meteringISO = metadata.meteringISO
        updated.shootLocation = text(metadata.shootLocation)
        updated.devProcess = text(metadata.devProcess)
        updated.devMachine = text(metadata.devMachine)
        updated.devLab = text(metadata.devLab)
        updated.labCompletedAt = metadata.labCompletedAt
        updated.archiveNotes = text(metadata.notes)
        try rollStore.updateRoll(updated)
        refresh()
        guard let result = roll(rollID) else { throw RollError.notImported }
        return result
    }

    // MARK: - 封卷 / 冲扫（决策 #14：不人为延时，封卷即入队开泵）

    /// 封卷（同步）：状态转 developing 并建冲扫任务——落地胶卷架时已是「冲扫中」。
    /// 无冲扫中枢（预览/测试装配）时只转状态不入队。
    func seal(rollID: Int64) throws {
        guard let roll = roll(rollID), roll.status == "shooting", roll.shotCount > 0 else { return }
        if let developCenter {
            _ = try developCenter.enqueue(rollID: rollID)
        } else {
            var sealed = roll
            sealed.status = "developing"
            sealed.sealedAt = .now
            try rollStore.updateRoll(sealed)
        }
        refresh()
    }

    /// 封卷后的前台泵：权限 / iOS 26 续跑任务 / 泵收尾通知由中枢负责。
    func startDevelop(rollID: Int64) async {
        guard let developCenter else { return }
        await developCenter.startPumping(rollID: rollID)
        refresh()
        reloadFrames(rollID: rollID)
    }

    /// 封卷 + 冲扫一气呵成（测试与无导航场景用）。
    func sealAndDevelop(rollID: Int64) async {
        do { try seal(rollID: rollID) } catch { return }
        await startDevelop(rollID: rollID)
    }

    // MARK: - 导入真实胶卷（W5：草稿暂存 / 可读后封卷 / 失联占位）

    /// 未完成导入草稿（杀进程续导入口；同一时间至多一份）。
    var pendingImportDraft: ImportDraft? {
        importEngine?.incompleteDraft()
    }

    /// 封卷入架：可读后封卷（引擎复验兜底）→ 清理草稿 → 刷新列表。
    @discardableResult
    func finalizeImport(_ draft: ImportDraft) throws -> Roll {
        guard let importEngine else { throw RollError.sealed }
        let rollID = try importEngine.createRoll(from: draft, rollStore: rollStore, photoStore: photoStore)
        importEngine.deleteDraft(draft)
        refresh()
        return roll(rollID)!
    }

    func finalizeImportAsync(_ draft: ImportDraft) async throws -> Roll {
        guard let importEngine else { throw RollError.sealed }
        let rollStore = self.rollStore
        let photoStore = self.photoStore
        let rollID = try await Task.detached(priority: .userInitiated) {
            try importEngine.createRoll(from: draft, rollStore: rollStore, photoStore: photoStore)
        }.value
        importEngine.deleteDraft(draft)
        refresh()
        guard let result = roll(rollID) else { throw RollError.notImported }
        return result
    }

    /// 放弃草稿：清理暂存目录。
    func discardImportDraft(_ draft: ImportDraft) {
        importEngine?.deleteDraft(draft)
    }

    /// 导出器装配（W7 导出面板）：sidecar 随卷库目录，原图来源带 PhotoStore（剥 GPS 副本导出）。
    func makeExporter() -> RollExporter {
        RollExporter(
            rollStore: rollStore,
            library: PHSystemPhotoLibrary(),
            albumStoreDirectory: rollStore.directory,
            photoStore: photoStore
        )
    }

    // MARK: - 冲扫进度跟随

    /// 轮询中枢泵状态：泵运行期间与收尾后刷新卷/任务缓存，架徽标与进度条随之更新。
    private func startWatchingDevelop() {
        guard developCenter != nil, watchTask == nil else { return }
        watchTask = Task { @MainActor [weak self] in
            var wasPumping = false
            while !Task.isCancelled {
                guard let self else { return }
                let pumping = self.developCenter?.isPumping ?? false
                if pumping || wasPumping {
                    let store = self.rollStore
                    let version = self.refreshVersion
                    // Apple: SwiftUI Task 继承 MainActor；同步磁盘读取须显式离开它。
                    // https://developer.apple.com/documentation/xcode/improving-app-responsiveness
                    let snapshot = await Task.detached(priority: .utility) {
                        let rolls = (try? store.listRollsForShelf()) ?? []
                        var tasks: [Int64: DevelopTask] = [:]
                        for roll in rolls {
                            guard let id = roll.id,
                                  let task = try? store.latestDevelopTask(rollID: id) else { continue }
                            tasks[id] = task
                        }
                        return (rolls, tasks)
                    }.value
                    if !Task.isCancelled && version == self.refreshVersion {
                        self.applyDevelopSnapshot(rolls: snapshot.0, tasks: snapshot.1)
                    }
                }
                wasPumping = pumping
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}

// MARK: - 预览样例

extension RollLibrary {
    /// #Preview 用确定性样例：一卷拍摄中（半格已拍 5 张）、一卷已成片（含旁注与成片文件）。
    @MainActor
    static var preview: RollLibrary {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-preview-\(UUID().uuidString)", isDirectory: true)
        // 预览装配失败 = 引擎/文件系统级问题，直接暴露
        let rollStore = try! RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let photoStore = try! PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let importEngine = try? ImportEngine(directory: root.appendingPathComponent("imports", isDirectory: true))
        let library = RollLibrary(rollStore: rollStore, photoStore: photoStore, developCenter: nil,
                                  importEngine: importEngine)
        RollLibrarySeed.seedPreview(rollStore: rollStore, photoStore: photoStore)
        library.refresh()
        return library
    }
}
