//
//  RollLibrarySeed.swift
//  IFC Cam
//
//  真实库的确定性种子（预览 / UI 测试夹具共用）：
//  拍摄路径走 RollLibrary.insertShot 真实落库（原图 + 帧 + 计数），
//  成片直接写 rendered/ + 更新帧与卷状态（同步、不建任务、不发通知）。
//  nonisolated：只在启动早期或预览装配时同步调用，不经过 @MainActor 会话层。
//

import Foundation

enum RollLibrarySeed {

    /// 拍一张（合成原片）并落库；调用方负责两拍之间过片。
    @discardableResult
    static func shoot(rollStore: RollStore, photoStore: PhotoStore, rollID: Int64, index: Int) throws -> Int64 {
        guard let photo = SyntheticCapture.photo(index: index) else {
            throw SyntheticCapture.FactoryError.pixels
        }
        return try RollLibrary.insertShot(rollStore: rollStore, photoStore: photoStore, rollID: rollID, photo: photo)
    }

    /// 过片（种子版，与 RollLibrary.advance 同规则，直接写库）。
    static func advance(rollStore: RollStore, rollID: Int64) throws {
        guard var roll = try rollStore.roll(rollID), roll.pendingAdvance != 0 else { return }
        if roll.halfMode == "twin", roll.currentSlot == "A" {
            roll.currentSlot = "B"
        } else {
            roll.currentSeq += 1
            roll.currentSlot = "A"
        }
        roll.pendingAdvance = 0
        try rollStore.updateRoll(roll)
    }

    /// 连拍 N 张（拍一张过一次片）。
    static func shootBurst(rollStore: RollStore, photoStore: PhotoStore, rollID: Int64, count: Int, fromIndex base: Int) throws {
        for i in 0..<count {
            try shoot(rollStore: rollStore, photoStore: photoStore, rollID: rollID, index: base + i)
            try advance(rollStore: rollStore, rollID: rollID)
        }
    }

    /// 同步「冲扫完成」：每帧写一份成片文件并标 rendered，卷转 developed。
    /// 夹具专用——不建 develop_tasks、不发通知、不走管线（流水线正确性由 F2/F4 测试覆盖）。
    static func markDeveloped(rollStore: RollStore, photoStore: PhotoStore, rollID: Int64) throws {
        let frames = try rollStore.frames(rollID: rollID)
        for frame in frames {
            let slotBias = frame.halfSlot == "B" ? 50 : 0
            let data = try SyntheticCapture.makeHEIF(index: frame.seq * 3 + slotBias)
            let name = try rollStore.saveRendered(data)
            var rendered = frame
            rendered.renderStatus = "rendered"
            rendered.renderedPath = name
            try rollStore.updateFrame(rendered)
        }
        guard var roll = try rollStore.roll(rollID) else { return }
        roll.status = "developed"
        roll.sealedAt = roll.sealedAt ?? .now
        roll.developedAt = .now
        try rollStore.updateRoll(roll)
    }

    // MARK: - 组装好的场景

    /// #Preview：一卷拍摄中（半格 5 张）+ 一卷已成片（12 格满卷，第 2 格带旁注）。
    static func seedPreview(rollStore: RollStore, photoStore: PhotoStore) {
        try? seedShooting(rollStore: rollStore, photoStore: photoStore,
                          stock: .nuanyang400, format: .twin, capacity: 36, shots: 5)
        if let done = try? seedDeveloped(rollStore: rollStore, photoStore: photoStore,
                                         stock: .qingri100, capacity: 12, shots: 12) {
            try? writeNote(rollStore: rollStore, rollID: done, seq: 2, text: "海边的下午")
        }
    }

    /// UI 测试夹具：在拍卷（半格 3 张）+ 已成片卷（3 格，含旁注与成片）+ 导入卷。
    static func seedUITestFixture(rollStore: RollStore, photoStore: PhotoStore) {
        try? seedShooting(rollStore: rollStore, photoStore: photoStore,
                          stock: .nuanyang400, format: .twin, capacity: 12, shots: 3)
        if let done = try? seedDeveloped(rollStore: rollStore, photoStore: photoStore,
                                         stock: .qingri100, capacity: 12, shots: 3) {
            try? writeNote(rollStore: rollStore, rollID: done, seq: 2, text: "海边的下午")
        }
        _ = try? rollStore.insertRoll(Roll(
            name: "扫描导入卷", filmID: nil, capacity: 36,
            shotCount: 0, status: "developed", kind: "imported"
        ))
    }

    /// G2 格子柜夹具：给定胶卷子序列各装一卷、拍一张、置为已成片。
    static func seedDevelopedShelf(rollStore: RollStore, photoStore: PhotoStore, stocks: ArraySlice<FilmStock>, longNameFirst: Bool) throws {
        for (index, stock) in stocks.enumerated() {
            let rollID = try rollStore.insertRoll(Roll(
                name: longNameFirst && index == 0 ? "黄昏旅行与人像纪实的超长长长卷名" : stock.displayName,
                filmID: stock.id,
                capacity: index.isMultiple(of: 2) ? 36 : 12
            ))
            try shootBurst(rollStore: rollStore, photoStore: photoStore, rollID: rollID, count: 1, fromIndex: index * 11)
            try markDeveloped(rollStore: rollStore, photoStore: photoStore, rollID: rollID)
        }
    }

    /// 胶卷架分页/拖拽夹具：17 卷按 Shelf 01...17 排列，不占在拍卷。
    static func seedShelfPaging(rollStore: RollStore) {
        for index in stride(from: 16, through: 0, by: -1) {
            let stock = FilmStock.allStocks[index % FilmStock.allStocks.count]
            _ = try? rollStore.insertRoll(Roll(
                name: "Shelf \(String(format: "%02d", index + 1))",
                filmID: stock.id, capacity: 36,
                shotCount: 0, status: "developed", kind: "shot"
            ))
        }
    }

    /// 麦克风权限验收夹具：一卷半格在拍、A 格已拍 1 张（旁注/语音入口可达）。
    static func seedTwinRollFixture(rollStore: RollStore, photoStore: PhotoStore) {
        try? seedShooting(rollStore: rollStore, photoStore: photoStore,
                          stock: .nuanyang400, format: .twin, capacity: 12, shots: 1)
    }

    // MARK: - 零件

    @discardableResult
    private static func seedShooting(rollStore: RollStore, photoStore: PhotoStore,
                                     stock: FilmStock, format: FilmFormat, capacity: Int, shots: Int) throws -> Int64 {
        let rollID = try rollStore.insertRoll(Roll(
            name: stock.displayName, filmID: stock.id, capacity: capacity, halfMode: format.rawValue
        ))
        // 连拍 shots-1 张（每张间过片），最后一张保持「待过片」真实拍摄态
        if shots > 1 {
            try shootBurst(rollStore: rollStore, photoStore: photoStore, rollID: rollID, count: shots - 1, fromIndex: 0)
        }
        try shoot(rollStore: rollStore, photoStore: photoStore, rollID: rollID, index: shots - 1)
        return rollID
    }

    @discardableResult
    private static func seedDeveloped(rollStore: RollStore, photoStore: PhotoStore,
                                      stock: FilmStock, capacity: Int, shots: Int) throws -> Int64 {
        let rollID = try rollStore.insertRoll(Roll(
            name: stock.displayName, filmID: stock.id, capacity: capacity
        ))
        try shootBurst(rollStore: rollStore, photoStore: photoStore, rollID: rollID, count: shots, fromIndex: 7)
        try markDeveloped(rollStore: rollStore, photoStore: photoStore, rollID: rollID)
        return rollID
    }

    private static func writeNote(rollStore: RollStore, rollID: Int64, seq: Int, text: String) throws {
        guard let frame = try rollStore.frames(rollID: rollID).first(where: { $0.seq == seq && $0.halfSlot != "B" }),
              let frameID = frame.id else { return }
        try rollStore.writeNote(frameID: frameID, text: text)
    }
}
