//
//  MockRollStore.swift
//  IFC Cam
//
//  内存 mock 数据层：胶卷、普通模式照片库、旅行/图库占位集合。
//  待接入本工程 Store/PhotoStore（本地数据库+文件系统，铁律：原图永不改/封卷只读/缓存可重建）、
//  Engine 滤镜引擎（均已迁入，F1/F2 验证通过）与 F4 冲扫队列后整体替换；视图只依赖本类型的接口。
//

import Foundation

struct MockTrip: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var startDate: Date
    var endDate: Date

    init(id: UUID = UUID(), name: String, startDate: Date, endDate: Date) {
        self.id = id
        self.name = name
        self.startDate = startDate
        self.endDate = endDate
    }
}

struct MockAlbum: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

@MainActor
@Observable
final class MockRollStore {
    private(set) var rolls: [MockRoll] = []
    /// 普通模式照片库（非破坏性存储语义见决策 #8；骨架仅存占位元数据）。
    private(set) var library: [MockPhoto] = []
    var trips: [MockTrip] = []
    var albums: [MockAlbum] = []

    /// mock 冲扫是否自动完成。测试置 false 后手动调用 `completeDeveloping(_:)`。
    let autoCompleteDevelop: Bool

    init(autoCompleteDevelop: Bool = true) {
        self.autoCompleteDevelop = autoCompleteDevelop
    }

    // MARK: - 查询

    func roll(id: UUID) -> MockRoll? {
        rolls.first { $0.id == id }
    }

    /// 当前拍摄中的卷（首版同一时间只有一卷在拍，对齐 Web 行为）。
    var activeRoll: MockRoll? {
        rolls.first { $0.status == .shooting && $0.kind == .shot }
    }

    func rolls(matching query: String, in scope: ShelfScope) -> [MockRoll] {
        let scoped = rolls.filter { scope.contains($0) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return scoped }
        return scoped.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.film.displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    // MARK: - 胶卷动作

    /// 装入相机：开拍新卷（对齐 Web POST /rolls）。
    @discardableResult
    func loadFilm(_ film: FilmStock, format: FilmFormat, capacity: Int = 36) -> MockRoll {
        let roll = MockRoll(name: film.displayName, film: film, capacity: capacity, format: format)
        rolls.insert(roll, at: 0)
        return roll
    }

    /// 快门入口（胶片模式）。免过片开关开启时先自动过片再拍（默认关，保留扳手仪式）。
    @discardableResult
    func tapShutter(on roll: MockRoll, freeAdvance: Bool) -> MockPhoto? {
        if freeAdvance, roll.pendingAdvance, !roll.isFull {
            try? roll.advance()
        }
        return try? roll.shoot()
    }

    /// 普通模式快门：存原图占位 + 胶片模拟参数（待接入拍摄管线与可靠保存）。
    @discardableResult
    func captureNormal(filmSimID: String?) -> MockPhoto {
        let photo = MockPhoto(hue: Double(library.count * 29 % 100) / 100.0, filmSimID: filmSimID)
        library.insert(photo, at: 0)
        return photo
    }

    /// 冲洗封卷：卷转只读并立即开始后台处理（决策 #14，不人为延时——mock 用短计时模拟真实任务）。
    func develop(_ roll: MockRoll) {
        guard roll.status == .shooting, roll.shotCount > 0 else { return }
        roll.sealForDevelop()
        guard autoCompleteDevelop else { return }
        // mock 冲扫任务；待接入持久化冲扫队列（断点续冲，计划 F4 验证成果）。
        Task { [weak roll] in
            for step in 1...6 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                roll?.updateDevelopProgress(Double(step) / 7.0)
            }
            roll?.markDeveloped()
        }
    }

    /// 测试/调试用：手动完成冲扫。
    func completeDeveloping(_ roll: MockRoll) {
        roll.markDeveloped()
    }

    // MARK: - 预览样例

    /// #Preview 用确定性样例：一卷拍摄中、一卷已成片、若干普通模式照片。
    static var preview: MockRollStore {
        let store = MockRollStore(autoCompleteDevelop: false)
        let shooting = store.loadFilm(.nuanyang400, format: .twin, capacity: 36)
        for _ in 0..<5 {
            _ = store.tapShutter(on: shooting, freeAdvance: true)
        }
        let done = store.loadFilm(.qingri100, format: .full, capacity: 12)
        for _ in 0..<12 {
            _ = store.tapShutter(on: done, freeAdvance: true)
        }
        try? done.setNote(seq: 2, text: "海边的下午")
        store.develop(done)
        store.completeDeveloping(done)
        for _ in 0..<8 { store.captureNormal(filmSimID: FilmStock.moji400.id) }
        return store
    }
}

/// 胶卷架三标签（§3.4 胶卷册）。
enum ShelfScope: String, CaseIterable, Identifiable, Sendable {
    case shooting   // 拍摄中
    case developed  // 已成片（含冲扫中）
    case imported   // 导入卷

    var id: String { rawValue }

    func contains(_ roll: MockRoll) -> Bool {
        switch self {
        case .shooting:
            return roll.kind == .shot && roll.status == .shooting
        case .developed:
            return roll.kind == .shot && roll.status != .shooting
        case .imported:
            return roll.kind == .imported
        }
    }
}
