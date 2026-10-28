//
//  MockRoll.swift
//  IFC Cam
//
//  胶卷状态机（内存 mock）。规则对齐设计文档 §5.2/§5.3、决策 #29，
//  语义逐条对应 Web 端 app/rolls/machine.py（同一状态机行为跨端复用）。
//  生产视图已迁移到 Store/RollLibrary（rolls/frames 表，任务 A）；
//  本类型保留给 #Preview 与既有单元测试（状态机规则的对照实现）。
//

import Foundation

/// 画幅。rawValue 与 Web `half_mode` 取值对齐："full"=135画幅，"twin"=半格相机。
enum FilmFormat: String, CaseIterable, Identifiable, Sendable {
    case full
    case twin
    var id: String { rawValue }
}

/// 半格格位。整格拍摄恒为 A。
enum HalfSlot: String, Sendable {
    case a = "A"
    case b = "B"
}

enum RollStatus: String, Sendable {
    case shooting    // 拍摄中
    case developing  // 已封卷，冲扫中
    case developed   // 已成片
}

enum RollKind: String, Sendable {
    case shot      // 本机拍摄卷
    case imported  // 导入真实胶卷（导入即封卷，不调色）
}

/// 业务规则冲突，对齐 Web RollError（API 层 409）。
enum RollError: Error, Equatable {
    case sealed            // 胶卷已封卷
    case pendingAdvance    // 未过片：请先拨动过片扳手
    case noPendingAdvance  // 尚未拍摄，无需过片
    case full              // 胶卷已拍满
    case slotBPending      // 半格 B 张未拍完，不能切换画幅
    case noteOnBFrame      // 旁注只能写在 A 张
    case notSealed         // 未封卷：档案备注不可写
    case notImported       // 仅已导入卷可修改真实胶卷档案
    case deletingDeveloping // 冲扫中的卷不可删除（2026-10-26 胶卷架删除）
}

/// 照片占位。hue 仅用于骨架缩略图配色；待接入原图/成片文件后替换为真实资源引用。
struct MockPhoto: Identifiable, Hashable, Sendable {
    let id: UUID
    let takenAt: Date
    let hue: Double
    /// 普通模式所选胶片模拟（非破坏性：原图+参数，事后可换，决策 #8）。
    var filmSimID: String?

    init(id: UUID = UUID(), takenAt: Date = .now, hue: Double, filmSimID: String? = nil) {
        self.id = id
        self.takenAt = takenAt
        self.hue = hue
        self.filmSimID = filmSimID
    }
}

/// 一个画格。序号 seq 固定 1...capacity，永不重排（§3.4）。
/// 半格 A/B 两张照片共用一个画格；可选旁注存于 A，B 不单独存文字（决策 #29）。
struct MockFrame: Identifiable, Hashable, Sendable {
    enum NoteStatus: String, Sendable {
        case blank
        case written
    }

    let id: UUID
    let seq: Int
    var photoA: MockPhoto?
    var photoB: MockPhoto?
    var note: String?
    var noteStatus: NoteStatus
    /// 封卷后追加的档案备注，与原版文字分开展示，不改原成片（决策 #29）。
    var archiveNote: String?

    init(seq: Int) {
        self.id = UUID()
        self.seq = seq
        self.photoA = nil
        self.photoB = nil
        self.note = nil
        self.noteStatus = .blank
        self.archiveNote = nil
    }

    var hasPhoto: Bool { photoA != nil || photoB != nil }
}

/// 过片行程，供齿孔动画/震动用（§5.2）。
enum AdvanceTravel: String, Sendable {
    case full  // 整格
    case half  // 半格
}

@MainActor
@Observable
final class MockRoll: Identifiable {
    let id: UUID
    var name: String
    let film: FilmStock
    let kind: RollKind
    let capacity: Int
    private(set) var format: FilmFormat
    private(set) var status: RollStatus
    private(set) var shotCount: Int
    private(set) var currentSeq: Int
    private(set) var currentSlot: HalfSlot
    private(set) var pendingAdvance: Bool
    /// 冲扫进度 0...1（mock 计时推进；待接入真实冲扫队列）。
    private(set) var developProgress: Double
    var frames: [MockFrame]
    let startedAt: Date
    private(set) var sealedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        film: FilmStock,
        kind: RollKind = .shot,
        capacity: Int = 36,
        format: FilmFormat = .full,
        startedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.film = film
        self.kind = kind
        self.capacity = capacity
        self.format = format
        self.status = .shooting
        self.shotCount = 0
        self.currentSeq = 1
        self.currentSlot = .a
        self.pendingAdvance = false
        self.developProgress = 0
        self.frames = (1...capacity).map { MockFrame(seq: $0) }
        self.startedAt = startedAt
        self.sealedAt = nil
    }

    // MARK: - 计数与显示（技术修正 #8：张数与格位分开显示）

    /// 满卷判定对齐 Web：`current_seq > capacity`（最后一格拍完再过片即满）。
    var isFull: Bool { currentSeq > capacity }

    /// 计数器格号，满卷后钳制在 capacity（对齐 Web RollState.display）。
    var displaySeq: Int { min(currentSeq, capacity) }

    /// 计数器格位后缀：仅半格 B 显示「·B」（对齐 Web display 语义）。
    var slotSuffix: String {
        currentSlot == .b ? "·B" : ""
    }

    /// 本卷照片总容量（张）：半格一格两张。
    var photoCapacity: Int { capacity * (format == .twin ? 2 : 1) }

    /// 封卷确认用统计：只有 A 没有 B 的半格数（提前封卷时 B 留白）。
    var blankHalfCount: Int {
        frames.filter { $0.photoA != nil && $0.photoB == nil }.count
    }

    /// 封卷确认用统计：可写旁注但还没写的半格数。
    var unwrittenNoteCount: Int {
        frames.filter { $0.photoA != nil && $0.noteStatus == .blank }.count
    }

    // MARK: - 拍摄 / 过片（§5.2 时序）

    /// 按快门。调用方须保证照片已"落库"后再推进计数（语义对齐 Web shoot）。
    /// 免过片模式（设置开关，默认关）由调用层先 advance 再 shoot，不进入本方法。
    @discardableResult
    func shoot() throws -> MockPhoto {
        try checkOpen()
        if pendingAdvance { throw RollError.pendingAdvance }
        if currentSeq > capacity { throw RollError.full }
        let photo = MockPhoto(hue: Double((currentSeq * 37 + shotCount * 13) % 100) / 100.0)
        if format == .twin {
            switch currentSlot {
            case .a: frames[currentSeq - 1].photoA = photo
            case .b: frames[currentSeq - 1].photoB = photo
            }
        } else {
            frames[currentSeq - 1].photoA = photo
        }
        shotCount += 1
        pendingAdvance = true
        return photo
    }

    /// 过片。135画幅=整格；半格 12A→12B、12B→13A 各为半格行程。
    @discardableResult
    func advance() throws -> AdvanceTravel {
        try checkOpen()
        guard pendingAdvance else { throw RollError.noPendingAdvance }
        let travel: AdvanceTravel
        if format == .twin, currentSlot == .a {
            travel = .half
            currentSlot = .b            // 12A → 12B
        } else if format == .twin {
            travel = .half
            currentSeq += 1             // 12B → 13A
            currentSlot = .a
        } else {
            travel = .full
            currentSeq += 1
            currentSlot = .a
        }
        pendingAdvance = false
        return travel
    }

    /// 拍摄中切换画幅：仅允许在完整画格之间（未过片且不在半格 B 格）（§5.3）。
    func setFormat(_ newFormat: FilmFormat) throws {
        try checkOpen()
        if pendingAdvance { throw RollError.pendingAdvance }
        if currentSlot == .b { throw RollError.slotBPending }
        format = newFormat
    }

    // MARK: - 旁注（决策 #29 / §5.3）

    /// 封卷前写/改画格旁注；半格 B 不拥有独立文字。
    func setNote(seq: Int, text: String) throws {
        try checkOpen()
        let index = seq - 1
        guard frames.indices.contains(index) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        frames[index].note = clean.isEmpty ? nil : clean
        frames[index].noteStatus = clean.isEmpty ? .blank : .written
    }

    /// 封卷后追加档案备注：写 archiveNote，原 note 与成片不动。
    func setArchiveNote(seq: Int, text: String) throws {
        guard status != .shooting else { throw RollError.notSealed }
        let index = seq - 1
        guard frames.indices.contains(index) else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        frames[index].archiveNote = clean.isEmpty ? nil : clean
    }

    // MARK: - 封卷 / 冲扫（§3.2；后台处理由 MockRollStore 模拟，待接入冲扫队列）

    func sealForDevelop() {
        guard status == .shooting else { return }
        status = .developing
        sealedAt = .now
        developProgress = 0
    }

    func updateDevelopProgress(_ value: Double) {
        guard status == .developing else { return }
        developProgress = min(max(value, 0), 1)
    }

    func markDeveloped() {
        guard status == .developing else { return }
        developProgress = 1
        status = .developed
    }

    private func checkOpen() throws {
        if status != .shooting { throw RollError.sealed }
    }
}
