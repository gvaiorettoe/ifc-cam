//
//  DevelopCenterTests.swift
//  IFC CamTests
//
//  冲扫中枢（后台调度 + 完成通知）：
//  ① 前台发起冲扫全流程——入队、续跑任务提交、前台泵成片、完成通知带卷名与张数
//  ② 进入后台仍有未完成任务 → 兜底 BGProcessingTask；无任务不提交
//  ③ 后台唤醒续跑——queued 任务跑完，进度汇报到 (total,total)，返回 true
//  ④ 失败帧——任务照常收尾，通知带 failedCount，文案组装走失败变体
//  ⑤ 通知文案纯函数——done/failed 两变体均含卷名与对应数字
//  ⑥ 灵动岛驱动序列——start 一次（卷名+总张数）、end 一次（全帧收尾）、update 总量一致
//  ⑦ Widget 快照——冲扫中有 developActive 快照；收尾快照回空且拍摄中卷字段正确
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("冲扫中枢：后台调度与完成通知")
struct DevelopCenterTests {

    // MARK: - 测试替身

    private final class FakeSubmitter: DevelopBackgroundSubmitting, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var continuedCalls: [(title: String, subtitle: String)] = []
        private(set) var processingCalls = 0

        func submitContinued(title: String, subtitle: String) throws -> Bool {
            lock.lock()
            continuedCalls.append((title, subtitle))
            lock.unlock()
            return true
        }

        func submitProcessing(earliestBeginDate: Date?) throws {
            lock.lock()
            processingCalls += 1
            lock.unlock()
        }

        func cancelAll() {}
    }

    private final class FakeNotifier: DevelopNotifying, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var permissionRequests = 0
        private(set) var completions: [DevelopCompletion] = []

        func requestPermissionIfNeeded() async {
            lock.lock()
            permissionRequests += 1
            lock.unlock()
        }

        func notify(_ completion: DevelopCompletion) async {
            lock.lock()
            completions.append(completion)
            lock.unlock()
        }
    }

    private final class CountingProcessor: @unchecked Sendable {
        struct FakeRenderError: Error {}
        var failOnSeqs: Set<Int> = []
        private let lock = NSLock()
        private(set) var renderedSeqs: [Int] = []

        func processor() -> DevelopRunner.Processor {
            return { _, frame, _ in
                self.lock.lock()
                self.renderedSeqs.append(frame.seq)
                self.lock.unlock()
                if self.failOnSeqs.contains(frame.seq) { throw FakeRenderError() }
                return RenderOutput(data: Data([0x01, 0x02]), degraded: false, qcReasons: [])
            }
        }
    }

    private final class FakeActivityDriver: DevelopActivityDriving, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var starts: [(rollName: String, total: Int)] = []
        private(set) var updates: [(done: Int, total: Int)] = []
        private(set) var ends: [(done: Int, total: Int)] = []

        func start(rollName: String, total: Int) {
            lock.lock()
            starts.append((rollName, total))
            lock.unlock()
        }

        func update(done: Int, total: Int) {
            lock.lock()
            updates.append((done, total))
            lock.unlock()
        }

        func end(done: Int, total: Int) {
            lock.lock()
            ends.append((done, total))
            lock.unlock()
        }
    }

    private final class SnapshotRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var snapshots: [WidgetSnapshot] = []

        func writer() -> @Sendable (WidgetSnapshot) -> Void {
            return { snapshot in
                self.lock.lock()
                self.snapshots.append(snapshot)
                self.lock.unlock()
            }
        }
    }

    // MARK: - 装配

    private struct Rig {
        let root: URL
        let rollStore: RollStore
        let submitter: FakeSubmitter
        let notifier: FakeNotifier
        let counter: CountingProcessor
        let activityDriver: FakeActivityDriver
        let snapshots: SnapshotRecorder
        let center: DevelopCenter
    }

    @MainActor
    private func makeRig(supportsContinued: Bool) throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-develop-center", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photoStore = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let submitter = FakeSubmitter()
        let notifier = FakeNotifier()
        let counter = CountingProcessor()
        let activityDriver = FakeActivityDriver()
        let snapshots = SnapshotRecorder()
        let center = DevelopCenter(
            rollStore: rollStore,
            photoStore: photoStore,
            submitter: submitter,
            notifier: notifier,
            supportsContinued: supportsContinued,
            activityDriver: activityDriver,
            snapshotWriter: snapshots.writer(),
            processor: counter.processor()
        )
        return Rig(root: root, rollStore: rollStore, submitter: submitter,
                   notifier: notifier, counter: counter, activityDriver: activityDriver,
                   snapshots: snapshots, center: center)
    }

    /// N 张真照片 + 一卷 N 帧（shooting、shotCount=N）。
    private func makeRoll(_ rig: Rig, capacity: Int = 3, name: String = "中枢验证卷") throws -> Int64 {
        var photoIDs: [String] = []
        let photoStore = try PhotoStore(directory: rig.root.appendingPathComponent("photos", isDirectory: true))
        for i in 0..<capacity {
            let record = try photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: i))
            photoIDs.append(record.id)
        }
        let rollID = try rig.rollStore.insertRoll(
            Roll(name: name, filmID: "nuanyang400", capacity: capacity, shotCount: capacity)
        )
        for (index, photoID) in photoIDs.enumerated() {
            try rig.rollStore.insertFrame(Frame(rollID: rollID, seq: index + 1, photoID: photoID))
        }
        return rollID
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    // MARK: - 用例

    @MainActor
    @Test("前台发起：续跑任务提交 + 泵成片 + 完成通知")
    func foregroundFlow() async throws {
        let rig = try makeRig(supportsContinued: true)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig)

        await rig.center.enqueueAndStart(rollID: rollID)

        // 全帧渲染、卷转 developed
        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.allSatisfy { $0.renderStatus == "rendered" })
        #expect(try rig.rollStore.roll(rollID)?.status == "developed")
        #expect(rig.counter.renderedSeqs.sorted() == [1, 2, 3])

        // iOS 26 续跑任务已提交（标题/副标题非空）
        #expect(rig.submitter.continuedCalls.count == 1)
        #expect(rig.submitter.continuedCalls.first?.title.isEmpty == false)
        #expect(rig.submitter.continuedCalls.first?.subtitle.isEmpty == false)
        #expect(rig.submitter.processingCalls == 0)

        // 权限按场景申请一次；完成通知带卷名与张数
        #expect(rig.notifier.permissionRequests == 1)
        #expect(rig.notifier.completions == [
            DevelopCompletion(rollName: "中枢验证卷", total: 3, doneCount: 3, failedCount: 0)
        ])
    }

    @MainActor
    @Test("进入后台：有未完成任务提交兜底处理任务；无任务不提交")
    func backgroundFallback() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig)

        rig.center.appEnteredBackground()
        #expect(rig.submitter.processingCalls == 0)

        _ = try rig.center.enqueue(rollID: rollID)
        rig.center.appEnteredBackground()
        #expect(rig.submitter.processingCalls == 1)
    }

    @MainActor
    @Test("后台唤醒续跑：queued 任务跑完并汇报进度")
    func backgroundWake() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig)
        _ = try rig.center.enqueue(rollID: rollID)

        final class SinkBox: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var reports: [(Int, Int)] = []
            func sink() -> DevelopProgressSink {
                return { done, total in
                    self.lock.lock()
                    self.reports.append((done, total))
                    self.lock.unlock()
                }
            }
        }
        let box = SinkBox()
        let ok = await rig.center.pumpFromBackground(progressSink: box.sink())

        #expect(ok == true)
        #expect(rig.counter.renderedSeqs.sorted() == [1, 2, 3])
        #expect(box.reports.last?.0 == 3 && box.reports.last?.1 == 3)
        #expect(rig.notifier.completions.map(\.rollName) == ["中枢验证卷"])
    }

    @MainActor
    @Test("失败帧：任务收尾，通知带 failedCount；不支持续跑时不提交 continued")
    func failedFrames() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig)
        rig.counter.failOnSeqs = [2]

        await rig.center.enqueueAndStart(rollID: rollID)

        #expect(rig.submitter.continuedCalls.isEmpty)
        #expect(rig.notifier.completions == [
            DevelopCompletion(rollName: "中枢验证卷", total: 3, doneCount: 2, failedCount: 1)
        ])
        let frames = try rig.rollStore.frames(rollID: rollID)
        #expect(frames.first { $0.seq == 2 }?.renderStatus == "failed")
        #expect(frames.filter { $0.renderStatus == "rendered" }.count == 2)
    }

    @Test("通知文案：done/failed 两变体含卷名与数字")
    func notificationContent() {
        let done = DevelopNotificationContent.make(
            for: DevelopCompletion(rollName: "夏日 36", total: 36, doneCount: 36, failedCount: 0))
        #expect(done.title.isEmpty == false)
        #expect(done.body.contains("夏日 36"))
        #expect(done.body.contains("36"))

        let failed = DevelopNotificationContent.make(
            for: DevelopCompletion(rollName: "夏日 36", total: 36, doneCount: 34, failedCount: 2))
        #expect(failed.body.contains("夏日 36"))
        #expect(failed.body.contains("34"))
        #expect(failed.body.contains("2"))
        #expect(failed.body != done.body)
    }

    @MainActor
    @Test("灵动岛驱动：start 一次、end 一次、update 总量一致")
    func activityDriverSequence() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig)

        await rig.center.enqueueAndStart(rollID: rollID)

        #expect(rig.activityDriver.starts.count == 1)
        #expect(rig.activityDriver.starts.first?.rollName == "中枢验证卷")
        #expect(rig.activityDriver.starts.first?.total == 3)
        #expect(rig.activityDriver.ends.count == 1)
        #expect(rig.activityDriver.ends.first?.done == 3)
        #expect(rig.activityDriver.ends.first?.total == 3)
        // 轮询节拍不定，update 次数 0..N 皆合法，但总量必须一致、进度不越界
        for update in rig.activityDriver.updates {
            #expect(update.total == 3)
            #expect(update.done >= 0 && update.done <= 3)
        }
    }

    @MainActor
    @Test("Widget 快照：冲扫中有进行中快照；收尾回空且拍摄中卷字段正确")
    func widgetSnapshotFlow() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        // 在拍卷（不冲扫）：快照应持续展示它的余量
        _ = try rig.rollStore.insertRoll(
            Roll(name: "在拍卷", filmID: "nuanyang400", capacity: 36, shotCount: 5))
        let developRollID = try makeRoll(rig)

        await rig.center.enqueueAndStart(rollID: developRollID)

        let snaps = rig.snapshots.snapshots
        #expect(snaps.count >= 2)
        // 泵启动时存在「冲扫中」快照，带卷名与总张数
        #expect(snaps.contains {
            $0.developActive && $0.developRollName == "中枢验证卷" && $0.developTotal == 3
        })
        // 收尾快照：冲扫字段回空；拍摄中卷展示余量
        guard let last = snaps.last else { return }
        #expect(last.developActive == false)
        #expect(last.developRollName == nil)
        #expect(last.shootingRollName == "在拍卷")
        #expect(last.shootingShotCount == 5)
        #expect(last.shootingCapacity == 36)
        #expect(last.shootingRemaining == 31)
    }

    @MainActor
    @Test("拍后延迟预渲染落盘但不建任务，卷仍保持拍摄中", .timeLimit(.minutes(1)))
    func schedulePreRender() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }
        let rollID = try makeRoll(rig, capacity: 1)
        let frameID = try #require(try rig.rollStore.frames(rollID: rollID).first?.id)

        rig.center.schedulePreRender(frameID: frameID)
        var rendered = false
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            if try rig.rollStore.frame(frameID)?.renderStatus == "rendered" {
                rendered = true
                break
            }
        }
        #expect(rendered)
        #expect(rig.counter.renderedSeqs == [1])
        #expect(try rig.rollStore.roll(rollID)?.status == "shooting")
        #expect(try rig.rollStore.unfinishedDevelopTasks().isEmpty)
        #expect(rig.notifier.completions.isEmpty)
    }

    @MainActor
    @Test("新快门取消尚未开始的延迟预渲染", .timeLimit(.minutes(1)))
    func shutterCancelsDelayedPreRender() async throws {
        let rig = try makeRig(supportsContinued: false)
        defer { cleanup(rig) }

        rig.center.schedulePreRender(frameID: 999)
        rig.center.noteShutterStarted()
        try await Task.sleep(for: .milliseconds(900))
        #expect(rig.counter.renderedSeqs.isEmpty)
    }

    @Test("后台任务完成只上报一次：到期先报失败，被取消的工作收尾后不再重复上报")
    func backgroundTaskReportsCompletionOnce() {
        let completion = BackgroundTaskCompletion()
        var reports: [Bool] = []
        let fromExpiration = completion.report { reports.append(false) }
        let fromWork = completion.report { reports.append(true) }   // 被取消的工作随后收尾
        #expect(fromExpiration)
        #expect(!fromWork)
        #expect(reports == [false])
    }
}
