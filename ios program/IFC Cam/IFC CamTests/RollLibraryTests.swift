//
//  RollLibraryTests.swift
//  IFC CamTests
//
//  任务 A：卷库会话层（RollLibrary）验证——
//  ① 装卷：字段、在拍卷、架三标签归口与搜索
//  ② 整格拍摄：原图可靠保存 + 帧/计数落库，未过片禁拍，过片推进
//  ③ 满卷：最后一格拍完再过片即满，拒绝继续拍摄
//  ④ 半格：A→B→下一格行程，displayFrames 按 seq 成对，旁注只存 A
//  ⑤ 画幅切换守卫：未过片 / B 格位拒绝
//  ⑥ 旁注与档案备注：封卷前可改、封卷后只追加（决策 #29）
//  ⑦ 封卷冲扫：真 DevelopCenter + 假提交器/通知器/计数渲染器直冲到底
//  ⑧ 持久化重开：新实例读出同一批卷与帧
//
//  夹具与 DevelopRecoveryTests 同纪律：临时目录 + 用后清理。
//

import Foundation
import Observation
import Testing
@testable import IFC_Cam

@Suite("卷库会话层")
@MainActor
struct RollLibraryTests {

    // MARK: - 测试装配

    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let rollStore: RollStore
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-roll-library", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return try Rig(
            root: root,
            photoStore: PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true)),
            rollStore: RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        )
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private func library(_ rig: Rig, center: DevelopCenter? = nil) -> RollLibrary {
        RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore, developCenter: center)
    }

    private func shot(_ index: Int) throws -> CapturedPhoto {
        try #require(SyntheticCapture.photo(index: index))
    }

    @Test("冲洗揭示时长随画格增加而增长，限制在五秒并尊重减少动态效果")
    func revealTiming() {
        #expect(RollRevealTiming.duration(shotCount: 1, reduceMotion: false) == 1)
        #expect(RollRevealTiming.duration(shotCount: 36, reduceMotion: false) == 4.5)
        #expect(RollRevealTiming.duration(shotCount: 36, reduceMotion: false) <= 5)
        #expect(RollRevealTiming.duration(shotCount: 24, reduceMotion: false) >=
                RollRevealTiming.duration(shotCount: 12, reduceMotion: false))
        #expect(RollRevealTiming.duration(shotCount: 36, reduceMotion: true) == 0.2)
    }

    @Test("空卷回卷保留同一卷、画幅与一次性漏光决定；重装后可继续拍")
    func rewindAndReload() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let loaded = try library.loadFilm(.nuanyang400, format: .twin)
        let first = try library.rewindEmptyRoll(rollID: loaded.requireID)
        #expect(first.status == "rewound")
        #expect(first.halfMode == "twin")
        #expect(first.hasRewound)
        #expect(library.activeRoll?.id == nil)
        #expect(library.rewoundRolls.map(\.requireID) == [loaded.requireID])
        let reloaded = try library.reloadRewoundRoll(rollID: loaded.requireID)
        #expect(reloaded.status == "shooting")
        #expect(reloaded.requireID == loaded.requireID)
        let second = try library.rewindEmptyRoll(rollID: loaded.requireID)
        #expect(second.lightLeakSeq == first.lightLeakSeq)
        #expect(second.hasRewound)
    }

    @Test("漏光只改变目标成片副本的左边缘")
    func rewindLeakEffect() {
        let original = FloatImage(width: 10, height: 2, repeating: 0.2)
        let rendered = RewindLightLeak.apply(to: original)
        #expect(original.pixels[0] == 0.2)
        #expect(rendered.pixels[0] > original.pixels[0])
        #expect(rendered.pixels[(2 * 10 - 1) * 3] == original.pixels[(2 * 10 - 1) * 3])
    }

    // MARK: - 冲扫中枢假件（同 DevelopCenterTests 纪律）

    private final class FakeSubmitter: DevelopBackgroundSubmitting, @unchecked Sendable {
        func submitContinued(title: String, subtitle: String) throws -> Bool { true }
        func submitProcessing(earliestBeginDate: Date?) throws {}
        func cancelAll() {}
    }

    private final class FakeNotifier: DevelopNotifying, @unchecked Sendable {
        func requestPermissionIfNeeded() async {}
        func notify(_ completion: DevelopCompletion) async {}
    }

    /// 计数渲染器：产出与 seq 绑定的确定性 HEIF。
    private func countingProcessor() -> DevelopRunner.Processor {
        return { _, frame, _ in
            RenderOutput(
                data: try SyntheticCapture.makeHEIF(index: frame.seq * 17),
                degraded: false,
                qcReasons: []
            )
        }
    }

    private func makeCenter(_ rig: Rig) -> DevelopCenter {
        DevelopCenter(
            rollStore: rig.rollStore,
            photoStore: rig.photoStore,
            submitter: FakeSubmitter(),
            notifier: FakeNotifier(),
            supportsContinued: false,
            snapshotWriter: { _ in },
            processor: countingProcessor()
        )
    }

    // MARK: - ① 装卷与列表归口

    @Test("装卷：字段落库、成为在拍卷、架三标签归口正确、可按卷名/胶卷名搜索")
    func loadFilmAndScopes() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)

        let roll = try library.loadFilm(.nuanyang400, format: .twin, capacity: 24)
        #expect(roll.name == "暖色 400")
        #expect(roll.filmID == "nuanyang400")
        #expect(roll.halfMode == "twin" && roll.capacity == 24)
        #expect(roll.status == "shooting" && roll.kind == "shot")
        #expect(roll.currentSeq == 1 && roll.currentSlot == "A" && roll.pendingAdvance == 0)
        #expect(roll.photoCapacity == 48)

        #expect(library.activeRoll?.id == roll.id)
        #expect(library.rolls(matching: "", in: .shooting).map(\.id) == [roll.id])
        #expect(library.rolls(matching: "", in: .developed).isEmpty)
        #expect(library.rolls(matching: "", in: .imported).isEmpty)
        #expect(library.rolls(matching: "暖色", in: .shooting).count == 1)
        #expect(library.rolls(matching: "nuanyang", in: .shooting).isEmpty)  // 搜索按显示名
        #expect(library.rolls(matching: "不存在", in: .shooting).isEmpty)

        // 导入卷归入「导入卷」标签，不占在拍卷
        _ = try rig.rollStore.insertRoll(Roll(
            name: "扫描导入卷", filmID: nil, capacity: 36, shotCount: 0,
            status: "developed", kind: "imported"
        ))
        library.refresh()
        #expect(library.rolls(matching: "", in: .imported).count == 1)
        #expect(library.activeRoll?.id == roll.id)
    }

    // MARK: - ② 整格拍摄与过片

    @Test("整格：拍摄落原图+帧+计数单事务，未过片禁拍，过片后推进到下一格")
    func fullFrameShootAndAdvance() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.qingri100, format: .full, capacity: 3)

        let frame = try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        #expect(frame.seq == 1 && frame.halfType == "full" && frame.halfSlot == "A")
        #expect(frame.ev == 0)
        // 原图真实落盘且记录完整
        let photoID = try #require(frame.photoID)
        let record = try #require(try rig.photoStore.photo(id: photoID))
        #expect(FileManager.default.fileExists(atPath: rig.photoStore.fileURL(for: record).path))

        let after = try #require(library.roll(roll.requireID))
        #expect(after.shotCount == 1 && after.isPendingAdvance)
        #expect(after.displaySeq == 1 && after.slotSuffix == "")

        // 未过片禁拍
        #expect(throws: RollError.pendingAdvance) {
            try library.recordShot(rollID: roll.requireID, photo: try shot(2))
        }
        #expect(library.roll(roll.requireID)?.shotCount == 1)

        let travel = try library.advance(rollID: roll.requireID)
        #expect(travel == .full)
        #expect(library.roll(roll.requireID)?.currentSeq == 2)
        #expect(library.roll(roll.requireID)?.isPendingAdvance == false)
        #expect(throws: RollError.noPendingAdvance) {
            try library.advance(rollID: roll.requireID)
        }
    }

    // MARK: - ③ 满卷

    @Test("满卷：最后一格拍完再过片即满，继续拍摄抛 full")
    func fullRoll() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.moji400, format: .full, capacity: 2)

        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        try library.advance(rollID: roll.requireID)
        #expect(library.roll(roll.requireID)?.isFull == false)
        try library.recordShot(rollID: roll.requireID, photo: try shot(2))
        try library.advance(rollID: roll.requireID)

        let full = try #require(library.roll(roll.requireID))
        #expect(full.isFull)
        #expect(full.displaySeq == 2)  // 计数器格号钳制在容量
        #expect(throws: RollError.full) {
            try library.recordShot(rollID: roll.requireID, photo: try shot(3))
        }
    }

    // MARK: - ④ 半格

    @Test("半格：12A→12B→13A 行程，displayFrames 按 seq 成对，旁注只存 A")
    func twinSlotsAndGrouping() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.nuanyang400, format: .twin, capacity: 2)

        // 12A
        let frameA = try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        #expect(frameA.seq == 1 && frameA.halfSlot == "A")
        #expect(try library.advance(rollID: roll.requireID) == .half)
        #expect(library.roll(roll.requireID)?.currentSlot == "B")
        #expect(library.roll(roll.requireID)?.slotSuffix == "·B")
        #expect(library.roll(roll.requireID)?.currentSeq == 1)

        // 12B
        let frameB = try library.recordShot(rollID: roll.requireID, photo: try shot(2))
        #expect(frameB.seq == 1 && frameB.halfSlot == "B")
        #expect(try library.advance(rollID: roll.requireID) == .half)
        #expect(library.roll(roll.requireID)?.currentSeq == 2)
        #expect(library.roll(roll.requireID)?.currentSlot == "A")

        // 按 seq 成对：一格两帧
        let displayed = library.displayFrames(rollID: roll.requireID)
        #expect(displayed.count == 1)
        #expect(displayed[0].a?.id == frameA.id && displayed[0].b?.id == frameB.id)

        // 旁注写 A；B 永不持文字
        try library.writeNote(rollID: roll.requireID, seq: 1, text: "  海边的下午  ")
        let frames = library.frames(rollID: roll.requireID)
        #expect(frames.first { $0.halfSlot == "A" }?.note == "海边的下午")
        #expect(frames.first { $0.halfSlot == "A" }?.noteStatus == "written")
        #expect(frames.first { $0.halfSlot == "B" }?.note == nil)

        // 空串清除
        try library.writeNote(rollID: roll.requireID, seq: 1, text: "   ")
        #expect(library.frames(rollID: roll.requireID).first { $0.halfSlot == "A" }?.noteStatus == "blank")
    }

    // MARK: - ⑤ 画幅切换守卫

    @Test("切画幅：未过片与半格 B 格位拒绝；完整画格之间可切")
    func setFormatGuards() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 4)

        try library.setFormat(rollID: roll.requireID, .twin)
        #expect(library.roll(roll.requireID)?.halfMode == "twin")

        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        #expect(throws: RollError.pendingAdvance) {
            try library.setFormat(rollID: roll.requireID, .full)
        }
        try library.advance(rollID: roll.requireID)  // A → B
        #expect(throws: RollError.slotBPending) {
            try library.setFormat(rollID: roll.requireID, .full)
        }
    }

    // MARK: - ⑥ 档案备注（封卷后只追加）

    @Test("封卷后：writeNote 抛 sealed；appendArchiveNote 追加不改原注；未封卷追加抛 notSealed")
    func archiveNoteRules() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig, center: makeCenter(rig))
        let roll = try library.loadFilm(.qingri100, format: .full, capacity: 2)

        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        #expect(throws: RollError.notSealed) {
            try library.appendArchiveNote(rollID: roll.requireID, seq: 1, text: "还没封卷")
        }

        try library.writeNote(rollID: roll.requireID, seq: 1, text: "原旁注")
        await library.sealAndDevelop(rollID: roll.requireID)

        #expect(throws: RollError.sealed) {
            try library.writeNote(rollID: roll.requireID, seq: 1, text: "改原注")
        }
        try library.appendArchiveNote(rollID: roll.requireID, seq: 1, text: "第一条档案")
        try library.appendArchiveNote(rollID: roll.requireID, seq: 1, text: "第二条档案")

        let frameA = try #require(library.frames(rollID: roll.requireID).first { $0.seq == 1 })
        #expect(frameA.note == "原旁注")
        #expect(frameA.archiveNote == "第一条档案\n第二条档案")
    }

    // MARK: - ⑦ 封卷冲扫直冲到底

    @Test("封卷冲扫：卷转 developing→developed，帧 rendered 且成片文件落盘；封卷后禁拍")
    func sealAndDevelopStraightThrough() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig, center: makeCenter(rig))
        let roll = try library.loadFilm(.nuanyang400, format: .twin, capacity: 2)

        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        try library.advance(rollID: roll.requireID)
        try library.recordShot(rollID: roll.requireID, photo: try shot(2))
        try library.advance(rollID: roll.requireID)

        await library.sealAndDevelop(rollID: roll.requireID)

        let sealed = try #require(library.roll(roll.requireID))
        #expect(sealed.status == "developed")
        #expect(sealed.developedAt != nil)
        let frames = library.frames(rollID: roll.requireID)
        #expect(frames.count == 2)
        #expect(frames.allSatisfy { $0.renderStatus == "rendered" && $0.renderedPath != nil })
        for frame in frames {
            let url = rig.rollStore.renderedDirectory.appendingPathComponent(frame.renderedPath!)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        // 任务落库收尾
        let task = try #require(try rig.rollStore.latestDevelopTask(rollID: roll.requireID))
        #expect(task.status == "done" && task.doneCount == 2 && task.failedCount == 0)
        #expect(library.developFraction(rollID: roll.requireID) == 1)

        // 封卷后禁拍、禁过片、禁切画幅
        #expect(throws: RollError.sealed) {
            try library.recordShot(rollID: roll.requireID, photo: try shot(3))
        }
        #expect(throws: RollError.sealed) {
            try library.advance(rollID: roll.requireID)
        }
        #expect(throws: RollError.sealed) {
            try library.setFormat(rollID: roll.requireID, .full)
        }
        #expect(library.activeRoll == nil)
    }

    @Test("空卷封卷：未拍一张不产生任务、状态不变")
    func sealEmptyRollIsNoOp() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig, center: makeCenter(rig))
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 2)

        await library.sealAndDevelop(rollID: roll.requireID)

        #expect(library.roll(roll.requireID)?.status == "shooting")
        #expect(try rig.rollStore.latestDevelopTask(rollID: roll.requireID) == nil)
    }

    // MARK: - ⑧ 持久化重开

    @Test("同目录新实例：卷/帧/旁注/成片引用全部读回")
    func persistenceAcrossInstances() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let first = library(rig, center: makeCenter(rig))
        let roll = try first.loadFilm(.nuanyang400, format: .twin, capacity: 3)
        try first.recordShot(rollID: roll.requireID, photo: try shot(1))
        try first.advance(rollID: roll.requireID)
        try first.recordShot(rollID: roll.requireID, photo: try shot(2))
        try first.writeNote(rollID: roll.requireID, seq: 1, text: "重开校验")
        await first.sealAndDevelop(rollID: roll.requireID)

        // 全新库对象 + 全新会话层（模拟重启）
        let rollStore2 = try RollStore(directory: rig.rollStore.directory)
        let photoStore2 = try PhotoStore(directory: rig.photoStore.directory)
        let second = RollLibrary(rollStore: rollStore2, photoStore: photoStore2, developCenter: nil)

        let reopened = try #require(second.roll(roll.requireID))
        #expect(reopened.status == "developed")
        #expect(reopened.shotCount == 2)
        let frames = second.frames(rollID: roll.requireID)
        #expect(frames.count == 2)
        #expect(frames.first { $0.halfSlot == "A" }?.note == "重开校验")
        #expect(frames.allSatisfy { $0.renderStatus == "rendered" })
        let displayed = second.displayFrames(rollID: roll.requireID)
        #expect(displayed.count == 1 && displayed[0].a != nil && displayed[0].b != nil)
    }

    // MARK: - 提前封卷统计

    @Test("只拍半格 A 即封卷：blankHalf=1，B 留白不造帧，unwrittenNote 口径同 mock")
    func loneASealCounts() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig, center: makeCenter(rig))
        let roll = try library.loadFilm(.nuanyang400, format: .twin, capacity: 3)

        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        #expect(library.blankHalfCount(rollID: roll.requireID) == 1)
        #expect(library.unwrittenNoteCount(rollID: roll.requireID) == 1)

        await library.sealAndDevelop(rollID: roll.requireID)

        let frames = library.frames(rollID: roll.requireID)
        #expect(frames.count == 1)  // B 留白：不产生 B 帧记录
        #expect(frames[0].halfSlot == "A")
        let displayed = library.displayFrames(rollID: roll.requireID)
        #expect(displayed.count == 1 && displayed[0].b == nil)
        #expect(library.roll(roll.requireID)?.status == "developed")
    }

    // MARK: - 整卷删除（胶卷架长按/左滑删除，2026-10-26）

    @Test("删除已成片卷：卷/帧/任务记录与成片、原图文件一并清除")
    func deleteDevelopedRoll() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig, center: makeCenter(rig))
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 3)
        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        try library.advance(rollID: roll.requireID)
        await library.sealAndDevelop(rollID: roll.requireID)

        let framesBefore = library.frames(rollID: roll.requireID)
        #expect(!framesBefore.isEmpty)
        let renderedBefore = try FileManager.default
            .contentsOfDirectory(atPath: rig.rollStore.renderedDirectory.path)
            .filter { $0.hasSuffix(".heic") }
        #expect(!renderedBefore.isEmpty)

        try library.deleteRoll(rollID: roll.requireID)

        #expect(library.roll(roll.requireID) == nil)
        #expect(library.frames(rollID: roll.requireID).isEmpty)
        #expect(library.latestTasks[roll.requireID] == nil)
        let renderedAfter = try FileManager.default
            .contentsOfDirectory(atPath: rig.rollStore.renderedDirectory.path)
            .filter { $0.hasSuffix(".heic") }
        #expect(renderedAfter.isEmpty)
        // 原图一并清除：帧引用的 photoID 在 PhotoStore 中记录与文件都不可再查到
        for photoID in framesBefore.compactMap(\.photoID) {
            #expect(try rig.photoStore.photo(id: photoID) == nil)
        }
    }

    @Test("删除拍摄中卷：允许，未封卷也直接整卷移除")
    func deleteShootingRoll() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.qingri100, format: .full, capacity: 3)
        try library.recordShot(rollID: roll.requireID, photo: try shot(2))

        try library.deleteRoll(rollID: roll.requireID)

        #expect(library.roll(roll.requireID) == nil)
        #expect(library.activeRoll == nil)
        #expect(try rig.rollStore.roll(roll.requireID) == nil)
    }

    @Test("冲扫中的卷拒绝删除（RollError.deletingDeveloping）")
    func deleteDevelopingRollRejected() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 3)
        try library.recordShot(rollID: roll.requireID, photo: try shot(3))
        // 无冲扫中枢装配：封卷后只转状态（developing），模拟冲扫中
        try library.seal(rollID: roll.requireID)
        #expect(library.roll(roll.requireID)?.status == "developing")

        #expect(throws: RollError.deletingDeveloping) {
            try library.deleteRoll(rollID: roll.requireID)
        }
        #expect(library.roll(roll.requireID) != nil)
    }

    @Test("胶卷架排序：精确落格、分类隔离、重开保持且新卷仍最前")
    func reorderRollPersistsAcrossReopen() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let library = library(rig)
        let first = try library.loadFilm(.qingri100, format: .full)
        let second = try library.loadFilm(.nuanyang400, format: .full)
        let third = try library.loadFilm(.moji400, format: .full)
        let importedID = try rig.rollStore.insertRoll(Roll(
            name: "导入卷", filmID: nil, capacity: 36,
            shotCount: 0, status: "developed", kind: "imported"
        ))
        library.refresh()

        func ids(_ scope: ShelfScope) -> [Int64] {
            library.rolls(matching: "", in: scope).map(\.requireID)
        }
        #expect(ids(.shooting) == [third, second, first].map(\.requireID))
        #expect(try library.moveRoll(rollID: first.requireID, to: 1, in: .shooting))
        #expect(ids(.shooting) == [third, first, second].map(\.requireID))
        #expect(try library.moveRoll(rollID: first.requireID, to: 99, in: .shooting))
        #expect(ids(.shooting) == [third, second, first].map(\.requireID))
        #expect(try library.moveRoll(rollID: third.requireID, to: 1, in: .shooting))
        #expect(ids(.shooting) == [second, third, first].map(\.requireID))
        #expect(try library.moveRoll(rollID: third.requireID, to: 0, in: .shooting))
        #expect(ids(.shooting) == [third, second, first].map(\.requireID))
        #expect(ids(.imported) == [importedID])

        let reopened = RollLibrary(rollStore: rig.rollStore, photoStore: rig.photoStore, developCenter: nil)
        #expect(reopened.rolls(matching: "", in: .shooting).map(\.requireID)
            == [third, second, first].map(\.requireID))
        #expect(reopened.rolls(matching: "", in: .imported).map(\.requireID) == [importedID])
        let newest = try reopened.loadFilm(.qingri100, format: .full)
        #expect(reopened.rolls(matching: "", in: .shooting).map(\.requireID)
            == [newest, third, second, first].map(\.requireID))
        #expect(try reopened.moveRoll(rollID: Int64.max, to: 0, in: .shooting) == false)
    }

    // MARK: - 冲扫进度刷新（真机卡死回归）

    private actor DevelopGate {
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation { continuation = $0 }
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// 观察 SwiftUI 实际会收到的变更通知，而非只比较数组的值。
    @MainActor
    private final class DevelopRefreshProbe {
        private let library: RollLibrary
        private let rollID: Int64
        private var active = true
        private(set) var rollChanges = 0
        private(set) var frameChanges = 0

        init(library: RollLibrary, rollID: Int64) {
            self.library = library
            self.rollID = rollID
            trackRolls()
            trackFrames()
        }

        func stop() { active = false }

        private func trackRolls() {
            withObservationTracking {
                _ = library.rolls
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self = self, self.active else { return }
                    self.rollChanges += 1
                    self.trackRolls()
                }
            }
        }

        private func trackFrames() {
            withObservationTracking {
                _ = library.frames(rollID: rollID)
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self = self, self.active else { return }
                    self.frameChanges += 1
                    self.trackFrames()
                }
            }
        }
    }

    @Test("冲扫等待新帧时：未变化的卷与画格不重复触发界面刷新")
    func unchangedDevelopDataDoesNotInvalidateInterface() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let gate = DevelopGate()
        let center = DevelopCenter(
            rollStore: rig.rollStore,
            photoStore: rig.photoStore,
            submitter: FakeSubmitter(),
            notifier: FakeNotifier(),
            supportsContinued: false,
            snapshotWriter: { _ in },
            processor: { _, frame, _ in
                await gate.wait()
                return RenderOutput(
                    data: try SyntheticCapture.makeHEIF(index: frame.seq * 17),
                    degraded: false,
                    qcReasons: []
                )
            }
        )
        let library = library(rig, center: center)
        let roll = try library.loadFilm(.nuanyang400, format: .full, capacity: 1)
        try library.recordShot(rollID: roll.requireID, photo: try shot(1))
        try library.seal(rollID: roll.requireID)

        let pumping = Task { @MainActor in
            await library.startDevelop(rollID: roll.requireID)
        }
        try await Task.sleep(for: .milliseconds(200))
        let probe = DevelopRefreshProbe(library: library, rollID: roll.requireID)
        // 覆盖原实现两个 500ms 轮询周期；渲染仍被 gate 阻塞，数据不可能变化。
        try await Task.sleep(for: .milliseconds(1_150))
        probe.stop()
        await gate.resume()
        await pumping.value

        #expect(probe.rollChanges == 0, "未变化的卷列表不应每 500ms 重绘")
        #expect(probe.frameChanges == 0, "画格缓存不应在冲扫中周期性失效")
    }
}
