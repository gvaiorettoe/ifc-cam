//
//  RollStateMachineTests.swift
//  IFC CamTests
//
//  胶卷状态机关键迁移（对齐 Web app/rolls/machine.py 与设计文档 §5.2/§5.3）：
//  拍摄 → 过片 → 满卷封卷入口；半格 A/B 序号与共用旁注；封卷后拒绝再拍。
//

import Testing
@testable import IFC_Cam

@Suite("胶卷状态机")
struct RollStateMachineTests {

    @Test("拍摄后必须过片才能再拍（135 画幅）")
    @MainActor
    func shootRequiresAdvance() throws {
        let roll = MockRoll(name: "测试卷", film: .nuanyang400, capacity: 3)
        try roll.shoot()
        #expect(roll.pendingAdvance)
        #expect(throws: RollError.pendingAdvance) {
            try roll.shoot()
        }
        let travel = try roll.advance()
        #expect(travel == .full)
        #expect(roll.currentSeq == 2)
        try roll.shoot()
        #expect(roll.shotCount == 2)
    }

    @Test("满卷：最后一格拍完再过片即满，封卷入口可用，拒绝继续拍摄")
    @MainActor
    func fullRollEntersDevelopFlow() throws {
        let roll = MockRoll(name: "测试卷", film: .qingri100, capacity: 2)
        try roll.shoot()
        try roll.advance()
        #expect(!roll.isFull)
        try roll.shoot()
        try roll.advance()
        #expect(roll.isFull)
        // 计数器格号钳制在容量（对齐 Web display 语义）
        #expect(roll.displaySeq == 2)
        #expect(throws: RollError.full) {
            try roll.shoot()
        }
        #expect(throws: RollError.noPendingAdvance) {
            try roll.advance()
        }
        roll.sealForDevelop()
        #expect(roll.status == .developing)
        #expect(roll.sealedAt != nil)
    }

    @Test("封卷后拒绝再拍、过片、切换画幅与写旁注")
    @MainActor
    func sealedRollRejectsEverything() throws {
        let roll = MockRoll(name: "测试卷", film: .moji400, capacity: 2)
        try roll.shoot()
        try roll.advance()
        roll.sealForDevelop()
        #expect(throws: RollError.sealed) { try roll.shoot() }
        #expect(throws: RollError.sealed) { try roll.advance() }
        #expect(throws: RollError.sealed) { try roll.setFormat(.twin) }
        #expect(throws: RollError.sealed) { try roll.setNote(seq: 1, text: "hi") }
        // 封卷后追加文字走档案备注，不改原旁注与成片（决策 #29）
        try roll.setArchiveNote(seq: 1, text: "档案补充")
        #expect(roll.frames[0].archiveNote == "档案补充")
        #expect(roll.frames[0].note == nil)
    }

    @Test("半格 A/B 序号：1A 拍完过片到 1B，1B 拍完过片到 2A")
    @MainActor
    func halfFrameSlotSequence() throws {
        let roll = MockRoll(name: "测试卷", film: .nuanyang400, capacity: 2, format: .twin)

        try roll.shoot()
        #expect(roll.currentSeq == 1)
        #expect(roll.currentSlot == .a)
        #expect(roll.frames[0].photoA != nil)
        #expect(roll.frames[0].photoB == nil)

        var travel = try roll.advance()
        #expect(travel == .half)
        #expect(roll.currentSeq == 1)
        #expect(roll.currentSlot == .b)
        #expect(roll.slotSuffix == "·B")

        try roll.shoot()
        #expect(roll.frames[0].photoB != nil)
        #expect(roll.shotCount == 2)

        travel = try roll.advance()
        #expect(travel == .half)
        #expect(roll.currentSeq == 2)
        #expect(roll.currentSlot == .a)
        #expect(roll.slotSuffix == "")

        // A/B 共用一条旁注，存于 A；拍完 B 仍可修改（§5.3）
        try roll.setNote(seq: 1, text: "共用的旁注")
        #expect(roll.frames[0].note == "共用的旁注")
        #expect(roll.frames[0].noteStatus == .written)
    }

    @Test("半格 B 未拍完不能切换画幅；未过片也不能切换")
    @MainActor
    func halfFrameSwitchRules() throws {
        let roll = MockRoll(name: "测试卷", film: .nuanyang400, capacity: 3, format: .twin)
        try roll.shoot()
        #expect(throws: RollError.pendingAdvance) {
            try roll.setFormat(.full)
        }
        try roll.advance()   // 1A → 1B
        #expect(throws: RollError.slotBPending) {
            try roll.setFormat(.full)
        }
        try roll.shoot()     // 拍完 B
        try roll.advance()   // 1B → 2A，完整画格之间可切换
        try roll.setFormat(.full)
        #expect(roll.format == .full)
    }

    @Test("提前封卷：只拍 A 的半格计入空白 B 统计")
    @MainActor
    func earlySealCountsBlankB() throws {
        let roll = MockRoll(name: "测试卷", film: .nuanyang400, capacity: 3, format: .twin)
        try roll.shoot()      // 1A
        try roll.advance()    // → 1B
        try roll.shoot()      // 1B 补齐
        try roll.advance()    // → 2A
        try roll.shoot()      // 2A，B 未拍
        #expect(roll.blankHalfCount == 1)
        #expect(roll.unwrittenNoteCount == 2)
        #expect(roll.photoCapacity == 6)
    }

    @Test("store：免过片开启后可连拍；满卷与封卷后快门无效")
    @MainActor
    func storeFreeAdvanceAndSeal() throws {
        let store = MockRollStore(autoCompleteDevelop: false)
        let roll = store.loadFilm(.qingri100, format: .full, capacity: 2)
        #expect(store.tapShutter(on: roll, freeAdvance: true) != nil)
        #expect(store.tapShutter(on: roll, freeAdvance: true) != nil)
        #expect(roll.shotCount == 2)
        // 最后一格已拍未过片，尚未满（满卷 = 格位越过容量，与 Web full 判定一致）
        #expect(!roll.isFull)
        // 免过片先自动过片越过容量，随后快门按满卷拒绝
        #expect(store.tapShutter(on: roll, freeAdvance: true) == nil)
        #expect(roll.isFull)

        store.develop(roll)
        #expect(roll.status == .developing)
        #expect(store.tapShutter(on: roll, freeAdvance: true) == nil)
        store.completeDeveloping(roll)
        #expect(roll.status == .developed)
        #expect(roll.developProgress == 1)
    }

    @Test("store：同一时间只有一卷在拍；普通模式照片入库")
    @MainActor
    func storeActiveRollAndLibrary() {
        let store = MockRollStore(autoCompleteDevelop: false)
        #expect(store.activeRoll == nil)
        let roll = store.loadFilm(.moji400, format: .full, capacity: 36)
        #expect(store.activeRoll?.id == roll.id)
        store.captureNormal(filmSimID: FilmStock.moji400.id)
        #expect(store.library.count == 1)
        #expect(store.library[0].filmSimID == FilmStock.moji400.id)
    }
}
