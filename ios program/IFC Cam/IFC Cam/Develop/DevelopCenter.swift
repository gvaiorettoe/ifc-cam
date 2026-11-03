//
//  DevelopCenter.swift
//  IFC Cam
//
//  生产级冲扫中枢（此前 DevelopRunner 只在 LabView 调试验证页接线）：
//  - 持有生产 RollStore（Documents/rolls）与 liveProcessor 真管线泵；
//  - 启动恢复：recover + 续跑 queued/running 任务（F4 语义）；
//  - 前台发起冲扫时提交 iOS 26 续跑任务（用户切后台系统接着跑），
//    进入后台仍有未完成任务时兜底 BGProcessingTask；
//  - 泵收尾对「本次转 done 的任务」逐卷发本地完成通知；
//  - 进度轮询发布 progress，界面与灵动岛 Live Activity 共用同一数据源。
//
//  测试经构造注入假提交器/假通知器/计数渲染器，不触达系统单例。
//

import Foundation
import UserNotifications
import WidgetKit

@MainActor
@Observable
final class DevelopCenter {

    /// 本次冲扫任务的实时进度（rollName 供灵动岛/界面展示），无进行中任务时 nil。
    private(set) var progress: (done: Int, total: Int, rollName: String)?
    private(set) var isPumping = false
    private(set) var lastError: String?

    private let rollStore: RollStore
    private let runner: DevelopRunner
    private let submitter: any DevelopBackgroundSubmitting
    private let notifier: any DevelopNotifying
    /// 是否提交 iOS 26 续跑任务（生产按系统版本判定；测试注入）。
    private let supportsContinued: Bool
    /// 灵动岛驱动（nil = 不发起 Live Activity；测试注入假驱动）。
    private let activityDriver: (any DevelopActivityDriving)?
    /// Widget 快照写出（生产 = App Group 落盘 + 刷新小组件时间线；测试注入记录器）。
    private let snapshotWriter: @Sendable (WidgetSnapshot) -> Void

    init(rollStore: RollStore,
         photoStore: PhotoStore,
         submitter: any DevelopBackgroundSubmitting,
         notifier: any DevelopNotifying,
         supportsContinued: Bool,
         activityDriver: (any DevelopActivityDriving)? = nil,
         snapshotWriter: (@Sendable (WidgetSnapshot) -> Void)? = nil,
         processor: DevelopRunner.Processor? = nil) {
        self.rollStore = rollStore
        self.runner = DevelopRunner(
            rollStore: rollStore,
            photoStore: photoStore,
            processor: processor ?? DevelopRunner.liveProcessor()
        )
        self.submitter = submitter
        self.notifier = notifier
        self.supportsContinued = supportsContinued
        self.activityDriver = activityDriver
        self.snapshotWriter = snapshotWriter ?? { snapshot in
            snapshot.save()
            Task { @MainActor in
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    /// 生产装配：Documents/rolls + Documents/photos（真管线 CPU 参考路径，与 F2/F4 同一纪律）。
    static func production() -> DevelopCenter? {
        guard let stores = RollLibrary.makeProductionStores() else { return nil }
        return production(rollStore: stores.rollStore, photoStore: stores.photoStore)
    }

    /// 生产装配（既有库对版）：RollLibrary 持有生产库时经此共用同一对库构建中枢。
    static func production(rollStore: RollStore, photoStore: PhotoStore) -> DevelopCenter {
        let continued: Bool
        if #available(iOS 26.0, *) { continued = true } else { continued = false }
        #if DEBUG
        // UI 测试夹具运行：通知器降级为静默（不弹系统权限框，不打扰走查）。
        let notifier: any DevelopNotifying = UITestFixtureMode.current != nil
            ? SilentDevelopNotifier()
            : UserNotificationDevelopNotifier(center: .current())
        #else
        let notifier: any DevelopNotifying = UserNotificationDevelopNotifier(center: .current())
        #endif
        return DevelopCenter(
            rollStore: rollStore,
            photoStore: photoStore,
            submitter: SystemDevelopBackgroundSubmitter(),
            notifier: notifier,
            supportsContinued: continued,
            activityDriver: LiveDevelopActivityDriver()
        )
    }

    var hasUnfinished: Bool {
        ((try? rollStore.unfinishedDevelopTasks()) ?? []).isEmpty == false
    }

    // MARK: - 启动恢复（F4：queued 从未开始、running 视为中断，均续跑）

    func recoverAndPumpOnLaunch() {
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            _ = try? rollStore.recover()
            refreshSnapshot()
            if hasUnfinished {
                await pumpWithNotification(progressSink: nil)
            }
        }
    }

    // MARK: - 入队与前台发起

    /// 仅入队（封卷 + 建任务，幂等语义同 DevelopRunner.enqueueDevelop）。
    @discardableResult
    func enqueue(rollID: Int64) throws -> Int64? {
        try runner.enqueueDevelop(rollID: rollID)
    }

    /// 封卷发起冲扫：入队 → 申请通知权限 → iOS 26 提交续跑任务（切后台不中断）→ 前台泵。
    /// 后台兜底由 appEnteredBackground() 提交 BGProcessingTask。
    func enqueueAndStart(rollID: Int64) async {
        do {
            _ = try enqueue(rollID: rollID)
        } catch {
            lastError = "\(error)"
            return
        }
        await startPumping(rollID: rollID)
    }

    /// 已入队后的前台发起（封卷可在界面层先行同步完成）：权限 → 续跑任务 → 前台泵。
    func startPumping(rollID: Int64) async {
        await notifier.requestPermissionIfNeeded()
        if supportsContinued {
            _ = try? submitter.submitContinued(
                title: String(localized: "develop.bg.title"),
                subtitle: String(localized: "develop.bg.subtitle \(0) \(max(taskTotal(rollID: rollID), 1))")
            )
        }
        await pumpWithNotification(progressSink: nil)
    }

    // MARK: - 拍后预渲染

    private var preRenderTasks: [Int64: Task<Void, Never>] = [:]

    /// 快门落库后稍候再预渲染；不创建冲洗任务，也不改变卷的拍摄中状态。
    func schedulePreRender(frameID: Int64) {
        preRenderTasks[frameID]?.cancel()
        preRenderTasks[frameID] = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self else { return }
            self.preRenderTasks[frameID] = nil
            self.runner.enqueuePreRender(frameID: frameID)
            try? await self.runner.pump()
        }
    }

    /// 新快门只取消尚未开始的延迟任务；已开始的渲染由同一串行泵完成。
    func noteShutterStarted() {
        for task in preRenderTasks.values { task.cancel() }
        preRenderTasks.removeAll()
    }

    // MARK: - 后台入口

    /// App 进入后台：仍有未完成任务时兜底提交 BGProcessingTask。
    /// （iOS 26 下续跑任务通常已在队列；两个任务路由同一泵，NSLock 串行，重复提交无害。）
    func appEnteredBackground() {
        refreshSnapshot()
        guard hasUnfinished else { return }
        try? submitter.submitProcessing(earliestBeginDate: nil)
    }

    /// 系统后台任务入口（processing / continued 共用）。返回 true = 无剩余未完成任务。
    /// 前台泵在跑时持续汇报其进度，直至收尾；过期由系统取消本调用栈。
    func pumpFromBackground(progressSink: DevelopProgressSink?) async -> Bool {
        // The continued task owns background runtime while the already-started
        // pump finishes. A fixed 10-second wait ended that runtime for long rolls.
        // https://github.com/fluttercommunity/flutter_workmanager/blob/main/docs/quickstart.mdx
        while isPumping {
            if Task.isCancelled { return false }
            refreshProgress(sink: progressSink)
            try? await Task.sleep(for: .milliseconds(500))
        }
        if Task.isCancelled { return false }
        _ = try? rollStore.recover()
        await pumpWithNotification(progressSink: progressSink)
        return !hasUnfinished
    }

    // MARK: - 泵（通知 + 进度发布）

    private func pumpWithNotification(progressSink: DevelopProgressSink?) async {
        guard !isPumping else { return }
        isPumping = true
        defer {
            isPumping = false
            progress = nil
        }
        let beforeIDs = Set(((try? rollStore.unfinishedDevelopTasks()) ?? []).compactMap(\.id))
        // 灵动岛：以首个未完成任务为展示对象发起活动。
        if let first = try? rollStore.unfinishedDevelopTasks().first,
           let roll = try? rollStore.roll(first.rollID) {
            activityDriver?.start(rollName: roll.name, total: first.total)
        }
        refreshSnapshot()
        let store = rollStore
        let monitor = Task { [weak self] in
            while !Task.isCancelled {
                // 与成片写盘并行的 SQLite 查询可能等待磁盘；只把显示更新放回 MainActor。
                let snapshot = await Task.detached(priority: .utility) { () -> (DevelopTask, Roll)? in
                    guard let task = try? store.unfinishedDevelopTasks().first,
                          let roll = try? store.roll(task.rollID) else { return nil }
                    return (task, roll)
                }.value
                if Task.isCancelled { break }
                self?.applyProgress(snapshot, sink: progressSink)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        do {
            try await runner.pump()
        } catch {
            // InjectedDevelopKill 仅测试注入；生产 pump 任务级失败已落库，不上抛。
        }
        monitor.cancel()
        await monitor.value
        // 终态汇报：泵快于轮询节拍时监视器可能从未触发，按各任务落库的最终计数补一次。
        // 并上实际处理的任务，覆盖预渲染期间新到且在本轮迅速完成的正式任务。
        let completedIDs = beforeIDs.union(runner.lastPumpTaskIDs)
        var finalDone = 0
        var finalTotal = 0
        for id in completedIDs.sorted() {
            if let task = try? rollStore.developTask(id) {
                finalDone = task.doneCount + task.failedCount
                finalTotal = task.total
                progressSink?(finalDone, finalTotal)
            }
        }
        refreshProgress(sink: nil)
        if finalTotal > 0 {
            activityDriver?.end(done: finalDone, total: finalTotal)
        }
        for id in completedIDs {
            guard let task = try? rollStore.developTask(id),
                  task.status == "done",
                  let roll = try? rollStore.roll(task.rollID) else { continue }
            await notifier.notify(DevelopCompletion(
                rollName: roll.name,
                total: task.total,
                doneCount: task.doneCount,
                failedCount: task.failedCount
            ))
        }
        refreshSnapshot()
    }

    private func refreshProgress(sink: DevelopProgressSink?) {
        let snapshot: (DevelopTask, Roll)?
        if let task = try? rollStore.unfinishedDevelopTasks().first,
           let roll = try? rollStore.roll(task.rollID) {
            snapshot = (task, roll)
        } else {
            snapshot = nil
        }
        applyProgress(snapshot, sink: sink)
    }

    private func applyProgress(_ snapshot: (DevelopTask, Roll)?, sink: DevelopProgressSink?) {
        guard let (task, roll) = snapshot else {
            progress = nil
            return
        }
        let done = task.doneCount + task.failedCount
        if progress?.done != done || progress?.total != task.total || progress?.rollName != roll.name {
            progress = (done, task.total, roll.name)
        }
        sink?(done, task.total)
        activityDriver?.update(done: done, total: task.total)
    }

    /// 组装并写出 App Group 小组件快照（胶卷余量 + 冲扫进度）。
    /// 卷状态变化（开卷/拍摄/封卷）处也应调用——胶片模式接真库时统一走这里。
    func refreshSnapshot() {
        let shooting = (try? rollStore.listRolls())?.first(where: { $0.status == "shooting" })
        let active = try? rollStore.unfinishedDevelopTasks().first
        let activeRoll = active.flatMap { try? rollStore.roll($0.rollID) }
        snapshotWriter(WidgetSnapshot(
            shootingRollName: shooting?.name,
            shootingShotCount: shooting?.shotCount ?? 0,
            shootingCapacity: shooting?.capacity ?? 0,
            developActive: active != nil,
            developRollName: activeRoll?.name,
            developDone: (active?.doneCount ?? 0) + (active?.failedCount ?? 0),
            developTotal: active?.total ?? 0,
            updatedAt: .now
        ))
    }

    private func taskTotal(rollID: Int64) -> Int {
        (try? rollStore.latestDevelopTask(rollID: rollID)?.total) ?? 0
    }
}
