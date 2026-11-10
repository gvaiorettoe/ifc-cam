//
//  DevelopRecoveryTests.swift
//  IFC CamTests
//
//  计划 F4 验证：冲扫任务持久化 + 断点续冲。
//  ① 直冲到底：12 帧全 rendered、任务 done、卷 developed、入队幂等
//  ② 第 5 张前强杀（已提交 4 张）：新进程续跑只补 8 张，已渲染帧不重复渲染
//  ③ 成片已写库未提交时强杀：孤儿成片被 recover 清除，帧回 pending 重渲
//  ④ 失败帧 render_status=failed 可单独重试，且不覆盖已验证成片
//  ⑤ unfinishedDevelopTasks 只取 queued/running
//
//  强杀用 InjectedDevelopKill 在崩溃注入点模拟（等价 kill -9：无清理、无析构）。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("F4 冲扫中断恢复")
struct DevelopRecoveryTests {

    // MARK: - 测试装配

    private struct Stores {
        let root: URL
        let photoStore: PhotoStore
        let rollStore: RollStore
    }

    private func makeStores() throws -> Stores {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-f4", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photoStore = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        return Stores(root: root, photoStore: photoStore, rollStore: rollStore)
    }

    private func cleanup(_ stores: Stores) {
        try? FileManager.default.removeItem(at: stores.root)
    }

    /// 12 张真照片落 PhotoStore + 一卷 12 帧（full 模式，ev=0）。
    private func makeFullRoll(_ stores: Stores, capacity: Int = 12) throws -> Int64 {
        var photoIDs: [String] = []
        for i in 0..<capacity {
            let record = try stores.photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: i))
            photoIDs.append(record.id)
        }
        let rollID = try stores.rollStore.insertRoll(
            Roll(name: "F4验证卷", filmID: "nuanyang400", capacity: capacity, shotCount: capacity)
        )
        for (index, photoID) in photoIDs.enumerated() {
            try stores.rollStore.insertFrame(
                Frame(rollID: rollID, seq: index + 1, photoID: photoID)
            )
        }
        return rollID
    }

    /// 计数渲染器：记录每次调用的 seq；failOnSeqs 中的帧抛错；产出复用测试图字节。
    private final class CountingProcessor: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls: [Int] = []
        var failOnSeqs: Set<Int> = []

        struct FakeRenderError: Error {}

        func record(_ seq: Int) { lock.lock(); calls.append(seq); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return calls.count }
    }

    private func processor(_ counter: CountingProcessor) -> DevelopRunner.Processor {
        return { _, frame, _ in
            counter.record(frame.seq)
            if counter.failOnSeqs.contains(frame.seq) {
                throw CountingProcessor.FakeRenderError()
            }
            // 产出与 seq 绑定的确定性字节，便于断言「文件未被改写」
            return RenderOutput(
                data: try TestImageFactory.makeHEIF(index: frame.seq),
                degraded: false,
                qcReasons: []
            )
        }
    }

    private func framesBySeq(_ stores: Stores, rollID: Int64) throws -> [Int: Frame] {
        Dictionary(uniqueKeysWithValues: try stores.rollStore.frames(rollID: rollID).map { ($0.seq, $0) })
    }

    // MARK: - ① 直冲到底 + 入队幂等

    @Test("直冲到底：12 帧全 rendered、任务 done、卷 developed；重复入队复用同一任务")
    func straightThrough() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores)
        let counter = CountingProcessor()
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                   processor: processor(counter))

        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        // 幂等：重复入队返回同一任务，不重复建单
        #expect(try runner.enqueueDevelop(rollID: rollID) == taskID)

        try await runner.pump()

        let task = try #require(try stores.rollStore.developTask(taskID))
        #expect(task.status == "done")
        #expect(task.total == 12 && task.doneCount == 12 && task.failedCount == 0)
        let roll = try #require(try stores.rollStore.roll(rollID))
        #expect(roll.status == "developed")
        #expect(roll.developedAt != nil)
        let frames = try stores.rollStore.frames(rollID: rollID)
        #expect(frames.allSatisfy { $0.renderStatus == "rendered" && $0.renderedPath != nil })
        #expect(counter.count == 12)
        // 成片文件真实存在
        for frame in frames {
            let url = stores.rollStore.renderedDirectory.appendingPathComponent(frame.renderedPath!)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        // 任务完成后空泵：done 任务不再被取出（语义同 ⑤），
        // 零渲染零跳过、渲染器不再被调用、任务保持 done
        try await runner.pump()
        #expect(runner.lastPumpStats.rendered == 0)
        #expect(runner.lastPumpStats.skipped == 0)
        #expect(counter.count == 12)
        #expect(try stores.rollStore.developTask(taskID)?.status == "done")
    }

    private final class MainActorProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var responsive = false

        func markResponsive() {
            lock.lock()
            responsive = true
            lock.unlock()
        }

        var isResponsive: Bool {
            lock.lock()
            defer { lock.unlock() }
            return responsive
        }
    }

    /// 在非 MainActor 上下文创建阻塞处理器，避免测试闭包继承主 Actor 后制造假死锁。
    /// 只阻塞首次调用，便于验证在途预渲染完成后正式任务可以继续。
    private final class BlockingProcessor: @unchecked Sendable {
        let entered = DispatchSemaphore(value: 0)
        private let released = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var callCount = 0
        private var recordedCalls: [Int] = []
        struct Timeout: Error {}

        var calls: [Int] {
            lock.lock()
            defer { lock.unlock() }
            return recordedCalls
        }

        nonisolated func processor() -> DevelopRunner.Processor {
            { _, frame, _ in
                self.lock.lock()
                self.callCount += 1
                self.recordedCalls.append(frame.seq)
                let shouldBlock = self.callCount == 1
                self.lock.unlock()
                if shouldBlock {
                    self.entered.signal()
                    guard self.released.wait(timeout: .now() + 5) == .success else {
                        throw Timeout()
                    }
                }
                return RenderOutput(
                    data: try TestImageFactory.makeHEIF(index: frame.seq),
                    degraded: false,
                    qcReasons: []
                )
            }
        }

        nonisolated func release() {
            released.signal()
        }
    }

    @MainActor
    @Test("渲染同步阻塞时 MainActor 仍能处理界面任务", .timeLimit(.minutes(1)))
    func pumpKeepsMainActorResponsive() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 1)
        let blocking = BlockingProcessor()
        defer { blocking.release() }
        let runner = DevelopRunner(
            rollStore: stores.rollStore,
            photoStore: stores.photoStore,
            processor: blocking.processor()
        )
        _ = try runner.enqueueDevelop(rollID: rollID)
        let pumping = Task { try await runner.pump() }

        var processorDidEnter = false
        for _ in 0..<200 {
            if blocking.entered.wait(timeout: .now()) == .success {
                processorDidEnter = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(processorDidEnter)

        let probe = MainActorProbe()
        let interfaceTask = Task { @MainActor in probe.markResponsive() }
        for _ in 0..<200 where !probe.isResponsive {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(probe.isResponsive, "渲染未释放前，主 Actor 应已执行界面任务")

        blocking.release()
        await interfaceTask.value
        try await pumping.value
    }

    // MARK: - ② 第 5 张前强杀 → 断点续冲

    @Test("处理到第 5 张时强杀：done_count=4 落库，换新实例续跑只新渲染 8 张且不动已渲染帧")
    func killAfterFourthFrame() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores)

        // 第一次「进程」：第 4 帧提交后强杀
        let counter1 = CountingProcessor()
        let runner1 = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                    processor: processor(counter1))
        var commits = 0
        runner1.phaseHook = { phase in
            if case .afterFrameCommit = phase {
                commits += 1
                if commits == 4 { throw InjectedDevelopKill(phase: phase) }
            }
        }
        let taskID = try #require(try runner1.enqueueDevelop(rollID: rollID))
        await #expect(throws: InjectedDevelopKill.self) { try await runner1.pump() }

        // 强杀现场：任务停 running、done_count=4 已落库
        let interrupted = try #require(try stores.rollStore.developTask(taskID))
        #expect(interrupted.status == "running")
        #expect(interrupted.doneCount == 4)
        let beforeFrames = try framesBySeq(stores, rollID: rollID)
        let donePaths = (1...4).map { beforeFrames[$0]!.renderedPath! }
        #expect((5...12).allSatisfy { beforeFrames[$0]!.renderStatus == "pending" })

        // 第二次「进程」：全新实例 + 启动恢复 + 续跑
        let rollStore2 = try RollStore(directory: stores.rollStore.directory)
        let photoStore2 = try PhotoStore(directory: stores.photoStore.directory)
        let counter2 = CountingProcessor()
        let runner2 = DevelopRunner(rollStore: rollStore2, photoStore: photoStore2,
                                    processor: processor(counter2))
        _ = try rollStore2.recover()
        try await runner2.pump()

        // 已渲染 4 帧不重复渲染（计数器只走了 5...12）；rendered_path 不变
        #expect(counter2.count == 8)
        #expect(counter2.calls.sorted() == [5, 6, 7, 8, 9, 10, 11, 12])
        let afterFrames = try framesBySeq(stores, rollID: rollID)
        #expect((1...4).map { afterFrames[$0]!.renderedPath! } == donePaths)
        #expect(runner2.lastPumpStats.skipped == 4)

        let task = try #require(try rollStore2.developTask(taskID))
        #expect(task.status == "done" && task.doneCount == 12)
        #expect(try rollStore2.roll(rollID)?.status == "developed")
    }

    // MARK: - ③ 写窗强杀（成片已写、DB 未提交）

    @Test("成片已写库未提交时强杀：孤儿成片被 recover 清除，帧回 pending 并被续跑重渲")
    func killInsideWriteWindow() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores)

        let counter1 = CountingProcessor()
        let runner1 = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                    processor: processor(counter1))
        var writes = 0
        runner1.phaseHook = { phase in
            if case .afterFileWrite = phase {
                writes += 1
                if writes == 3 { throw InjectedDevelopKill(phase: phase) }
            }
        }
        let taskID = try #require(try runner1.enqueueDevelop(rollID: rollID))
        await #expect(throws: InjectedDevelopKill.self) { try await runner1.pump() }

        // 现场：2 帧已提交，第 3 帧的成片是孤儿文件
        let renderedDir = stores.rollStore.renderedDirectory
        let orphansAtScene = try FileManager.default.contentsOfDirectory(atPath: renderedDir.path)
            .filter { $0.hasSuffix(".heic") }
        #expect(orphansAtScene.count == 3)  // 2 有主 + 1 孤儿

        // 新进程：recover 清孤儿 → 续跑从第 3 帧补起
        let rollStore2 = try RollStore(directory: stores.rollStore.directory)
        let photoStore2 = try PhotoStore(directory: stores.photoStore.directory)
        let counter2 = CountingProcessor()
        let runner2 = DevelopRunner(rollStore: rollStore2, photoStore: photoStore2,
                                    processor: processor(counter2))
        let report = try rollStore2.recover()
        #expect(report.orphanRenders == 1)
        #expect(try rollStore2.frame(framesBySeq(stores, rollID: rollID)[3]!.id!)?.renderStatus == "pending")

        try await runner2.pump()
        #expect(counter2.count == 10)  // 帧 3...12
        let task = try #require(try rollStore2.developTask(taskID))
        #expect(task.status == "done" && task.doneCount == 12 && task.failedCount == 0)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: renderedDir.path)
            .filter { $0.hasSuffix(".heic") }
        #expect(remaining.count == 12)
    }

    // MARK: - ④ 失败帧重试不覆盖已验证成片

    @Test("第 7 帧渲染失败：failed_count=1 整卷照完；重试只渲染该帧且其余成片逐字节不变")
    func failedFrameRetry() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores)
        let counter = CountingProcessor()
        counter.failOnSeqs = [7]
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                   processor: processor(counter))

        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        try await runner.pump()

        var frames = try framesBySeq(stores, rollID: rollID)
        #expect(frames[7]!.renderStatus == "failed" && frames[7]!.renderedPath == nil)
        #expect(frames[7]!.qcReasons != nil)
        #expect((1...12).filter { $0 != 7 }.allSatisfy { frames[$0]!.renderStatus == "rendered" })
        let task = try #require(try stores.rollStore.developTask(taskID))
        #expect(task.status == "done" && task.doneCount == 11 && task.failedCount == 1)
        #expect(try stores.rollStore.roll(rollID)?.status == "developed")

        // 重试前成片快照（路径 + 字节）
        let renderedDir = stores.rollStore.renderedDirectory
        func snapshot(_ seq: Int) throws -> (path: String, bytes: Data) {
            let path = frames[seq]!.renderedPath!
            return (path, try Data(contentsOf: renderedDir.appendingPathComponent(path)))
        }
        let before = try [1, 2, 12].map { try snapshot($0) }

        // 修好渲染器，重试
        counter.failOnSeqs = []
        let callsBeforeRetry = counter.count
        let retryID = try #require(try runner.retryFailed(rollID: rollID))
        #expect(retryID != taskID)  // 新任务行，历史不改写
        try await runner.pump()

        #expect(counter.count - callsBeforeRetry == 1)  // 只渲染第 7 帧
        #expect(counter.calls.last == 7)
        frames = try framesBySeq(stores, rollID: rollID)
        #expect(frames[7]!.renderStatus == "rendered")
        for (seq, old) in zip([1, 2, 12], before) {
            let now = try snapshot(seq)
            #expect(now.path == old.path, "帧 \(seq) 成片路径不得改变")
            #expect(now.bytes == old.bytes, "帧 \(seq) 成片字节不得被覆盖")
        }
        let retryTask = try #require(try stores.rollStore.developTask(retryID))
        #expect(retryTask.status == "done" && retryTask.total == 1 && retryTask.doneCount == 1)
    }

    // MARK: - ⑤ 续冲队列语义

    @Test("unfinishedDevelopTasks 只取 queued/running；done/failed 不取出")
    func unfinishedSemantics() throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 1)

        let taskID = try stores.rollStore.createDevelopTask(DevelopTask(rollID: rollID, total: 1))
        #expect(try stores.rollStore.unfinishedDevelopTasks().map(\.id) == [taskID])

        try stores.rollStore.markTaskRunning(taskID)
        #expect(try stores.rollStore.unfinishedDevelopTasks().map(\.id) == [taskID])

        try stores.rollStore.markTaskFailed(taskID, error: "测试失败态")
        #expect(try stores.rollStore.unfinishedDevelopTasks().isEmpty)
        #expect(try stores.rollStore.developTask(taskID)?.error == "测试失败态")

        let doneID = try stores.rollStore.createDevelopTask(DevelopTask(rollID: rollID, total: 1))
        try stores.rollStore.completeTaskAndRoll(taskID: doneID, rollID: rollID)
        #expect(try stores.rollStore.unfinishedDevelopTasks().isEmpty)
    }

    // MARK: - ⑥ 拍后预渲染与正式冲洗复用

    @Test("预渲染不创建任务；正式冲洗按真实画格计数并只补未渲染帧")
    func preRenderIsReusedByDevelop() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 3)
        let counter = CountingProcessor()
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                   processor: processor(counter))
        let frames = try stores.rollStore.frames(rollID: rollID)
        runner.enqueuePreRender(frameID: frames[0].id!)
        runner.enqueuePreRender(frameID: frames[1].id!)
        runner.enqueuePreRender(frameID: frames[0].id!)  // 去重
        try await runner.pump()

        #expect(counter.calls == [1, 2])
        #expect(try stores.rollStore.roll(rollID)?.status == "shooting")
        #expect(try stores.rollStore.unfinishedDevelopTasks().isEmpty)
        #expect(try stores.rollStore.frames(rollID: rollID).prefix(2).allSatisfy {
            $0.renderStatus == "rendered" && $0.renderedPath != nil
        })

        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        #expect(try stores.rollStore.developTask(taskID)?.doneCount == 2)
        try await runner.pump()

        #expect(counter.calls == [1, 2, 3], "预渲染画格不得再次进入处理器")
        #expect(runner.lastPumpStats.rendered == 1)
        #expect(runner.lastPumpStats.skipped == 2)
        let task = try #require(try stores.rollStore.developTask(taskID))
        #expect(task.status == "done" && task.doneCount == 3 && task.failedCount == 0)
    }

    @Test("漏光命中已预渲染画格：封卷失效旧片并重新渲染")
    func lightLeakInvalidatesPreRender() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 1)
        let counter = CountingProcessor()
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore,
                                   processor: processor(counter))
        let frameID = try #require(try stores.rollStore.frames(rollID: rollID).first?.id)
        runner.enqueuePreRender(frameID: frameID)
        try await runner.pump()
        let oldPath = try #require(try stores.rollStore.frame(frameID)?.renderedPath)

        var roll = try #require(try stores.rollStore.roll(rollID))
        roll.lightLeakSeq = 1
        try stores.rollStore.updateRoll(roll)
        _ = try runner.enqueueDevelop(rollID: rollID)
        #expect(try stores.rollStore.frame(frameID)?.renderStatus == "pending")
        #expect(try stores.rollStore.frame(frameID)?.renderedPath == nil)
        #expect(!FileManager.default.fileExists(
            atPath: stores.rollStore.renderedDirectory.appendingPathComponent(oldPath).path))

        try await runner.pump()
        #expect(counter.calls == [1, 1])
        #expect(try stores.rollStore.frame(frameID)?.renderStatus == "rendered")
    }

    @Test("在途预渲染遇到封卷：旧结果被拒绝，正式任务接管并完成", .timeLimit(.minutes(1)))
    func sealingDuringPreRenderLetsDevelopTakeOver() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 1)
        let blocking = BlockingProcessor()
        defer { blocking.release() }
        let runner = DevelopRunner(
            rollStore: stores.rollStore,
            photoStore: stores.photoStore,
            processor: blocking.processor()
        )
        let frameID = try #require(try stores.rollStore.frames(rollID: rollID).first?.id)
        runner.enqueuePreRender(frameID: frameID)
        let preRendering = Task { try await runner.pump() }

        var processorDidEnter = false
        for _ in 0..<200 {
            if blocking.entered.wait(timeout: .now()) == .success {
                processorDidEnter = true
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(processorDidEnter)

        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))
        let developing = Task { try await runner.pump() }
        blocking.release()
        try await preRendering.value
        try await developing.value

        #expect(blocking.calls == [1, 1], "在途旧片作废后，正式任务应重新渲染一次")
        #expect(try stores.rollStore.frame(frameID)?.renderStatus == "rendered")
        #expect(try stores.rollStore.developTask(taskID)?.status == "done")
        #expect(try stores.rollStore.roll(rollID)?.status == "developed")
    }

    // MARK: - ⑥ 取消（后台任务到期 → expirationHandler 取消工作）

    /// 门闩：首帧处理器在此等待测试发出取消；不响应取消，模拟不可中断的整帧渲染。
    private actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            for waiter in waiters { waiter.resume() }
            waiters.removeAll()
        }
    }

    @Test("首帧渲染中取消：泵抛出取消并退出，任务留 running；续跑只补剩余帧",
          .timeLimit(.minutes(1)))
    func cancelledPumpExitsAndResumes() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 4)
        let counter = CountingProcessor()
        let gate = Gate()
        let (started, startedSignal) = AsyncStream<Void>.makeStream()
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore) { _, frame, _ in
            counter.record(frame.seq)
            if frame.seq == 1 {
                startedSignal.yield()
                await gate.wait()
            }
            return RenderOutput(data: Data("rendered-\(frame.seq)".utf8), degraded: false, qcReasons: [])
        }
        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))

        let work = Task { try await runner.pump() }
        var signals = started.makeAsyncIterator()
        _ = await signals.next()   // 首帧渲染中
        work.cancel()
        await gate.open()

        // 修复前 pump 在此永不返回：反复取回同一个 running 任务空转（timeLimit 兜底）
        let result = await work.result
        #expect(throws: CancellationError.self) { try result.get() }

        let task = try #require(try stores.rollStore.developTask(taskID))
        #expect(task.status == "running")
        #expect(task.doneCount == 1 && task.failedCount == 0)
        let frames = try framesBySeq(stores, rollID: rollID)
        #expect(frames[1]?.renderStatus == "rendered")
        #expect([2, 3, 4].allSatisfy { frames[$0]?.renderStatus == "pending" })

        try await runner.pump()
        #expect(try stores.rollStore.developTask(taskID)?.status == "done")
        #expect(try stores.rollStore.roll(rollID)?.status == "developed")
        #expect(counter.calls == [1, 2, 3, 4], "已提交的首帧不应重渲")
    }

    @Test("可中断的渲染被取消：该帧保持 pending、不计 failed，任务留待续跑",
          .timeLimit(.minutes(1)))
    func cancelledRenderIsNotAFailure() async throws {
        let stores = try makeStores()
        defer { cleanup(stores) }
        let rollID = try makeFullRoll(stores, capacity: 2)
        let (started, startedSignal) = AsyncStream<Void>.makeStream()
        let runner = DevelopRunner(rollStore: stores.rollStore, photoStore: stores.photoStore) { _, frame, _ in
            startedSignal.yield()
            try await Task.sleep(for: .seconds(30))   // 取消即抛 CancellationError
            return RenderOutput(data: Data("rendered-\(frame.seq)".utf8), degraded: false, qcReasons: [])
        }
        let taskID = try #require(try runner.enqueueDevelop(rollID: rollID))

        let work = Task { try await runner.pump() }
        var signals = started.makeAsyncIterator()
        _ = await signals.next()
        work.cancel()

        let result = await work.result
        #expect(throws: CancellationError.self) { try result.get() }
        let task = try #require(try stores.rollStore.developTask(taskID))
        #expect(task.status == "running")
        #expect(task.doneCount == 0 && task.failedCount == 0)
        let frames = try framesBySeq(stores, rollID: rollID)
        #expect(frames.values.allSatisfy { $0.renderStatus == "pending" && $0.qcReasons == nil })
    }
}
