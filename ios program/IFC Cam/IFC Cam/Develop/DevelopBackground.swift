//
//  DevelopBackground.swift
//  IFC Cam
//
//  冲扫后台执行（待办清单 阶段 2：BackgroundTasks + 冲扫完成本地通知）。
//  - 标识符 top.ifccam.app.develop：BGProcessingTask，进入后台的兜底续跑（iOS 17.6+）。
//  - 标识符 top.ifccam.app.develop.continued：BGContinuedProcessingTask（iOS 26+），
//    前台封卷发起冲扫时提交，用户切后台由系统接着跑并自带进度展示。
//  - 注册必须在 App 启动完成前：IFC_CamApp.init() 调 DevelopBackgroundController.bootstrap()。
//  - 提交抽象为 DevelopBackgroundSubmitting，调度决策在测试里用假提交器断言。
//

import BackgroundTasks
import Foundation

/// 冲扫泵的进度汇报（done 已处理帧数 / total 任务总帧数）；灵动岛与系统任务进度共用。
typealias DevelopProgressSink = @Sendable (_ done: Int, _ total: Int) -> Void

/// 后台任务提交抽象——BGTaskScheduler 无法注入测试替身，决策逻辑经此协议断言。
protocol DevelopBackgroundSubmitting: Sendable {
    /// iOS 26+ 前台发起的续跑任务；返回 false = 系统不支持（调用方走 BGProcessingTask 回退）。
    func submitContinued(title: String, subtitle: String) throws -> Bool
    /// 后台处理任务（进入后台且仍有未完成任务时兜底）。
    func submitProcessing(earliestBeginDate: Date?) throws
    func cancelAll()
}

enum DevelopBackgroundIdentifier {
    static let processing = "top.ifccam.app.develop"
    static let continued = "top.ifccam.app.develop.continued"
}

/// 系统提交器：薄封装 BGTaskScheduler，不含决策逻辑。
struct SystemDevelopBackgroundSubmitter: DevelopBackgroundSubmitting {
    func submitContinued(title: String, subtitle: String) throws -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        let request = BGContinuedProcessingTaskRequest(
            identifier: DevelopBackgroundIdentifier.continued,
            title: title,
            subtitle: subtitle
        )
        // 暂时无法立即执行则排队；earliestBeginDate 对续跑任务无效，不设。
        request.strategy = .queue
        try BGTaskScheduler.shared.submit(request)
        return true
    }

    func submitProcessing(earliestBeginDate: Date?) throws {
        let request = BGProcessingTaskRequest(identifier: DevelopBackgroundIdentifier.processing)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = earliestBeginDate
        try BGTaskScheduler.shared.submit(request)
    }

    func cancelAll() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: DevelopBackgroundIdentifier.processing)
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: DevelopBackgroundIdentifier.continued)
        }
    }
}

/// 后台入口控制器：注册 launch handler，把系统任务桥接到注入的泵。
/// 进程级单例；泵在 App 入口环境装配后经 onBackgroundWake 注入（未注入时后台任务报失败）。
final class DevelopBackgroundController: @unchecked Sendable {
    static let shared = DevelopBackgroundController()

    private let lock = NSLock()
    private var _onBackgroundWake: (@Sendable (DevelopProgressSink?) async -> Bool)?

    /// 后台唤醒时执行的泵：参数为进度汇报（processing 任务为 nil）；返回 true = 无剩余未完成任务。
    var onBackgroundWake: (@Sendable (DevelopProgressSink?) async -> Bool)? {
        get { lock.lock(); defer { lock.unlock() }; return _onBackgroundWake }
        set { lock.lock(); _onBackgroundWake = newValue; lock.unlock() }
    }

    /// App.init() 内调用一次：注册两个标识符的 launch handler（启动完成前必须完成注册）。
    static func bootstrap() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: DevelopBackgroundIdentifier.processing,
            using: nil
        ) { task in
            shared.handleProcessing(task: task as! BGProcessingTask)
        }
        if #available(iOS 26.0, *) {
            BGTaskScheduler.shared.register(
                forTaskWithIdentifier: DevelopBackgroundIdentifier.continued,
                using: nil
            ) { task in
                shared.handleContinued(task: task as! BGContinuedProcessingTask)
            }
        }
    }

    private func handleProcessing(task: BGProcessingTask) {
        let completion = BackgroundTaskCompletion()
        let work = Task {
            let ok = await (onBackgroundWake?(nil) ?? false)
            completion.report { task.setTaskCompleted(success: ok) }
        }
        task.expirationHandler = {
            work.cancel()
            completion.report { task.setTaskCompleted(success: false) }
        }
    }

    @available(iOS 26.0, *)
    private func handleContinued(task: BGContinuedProcessingTask) {
        let completion = BackgroundTaskCompletion()
        let work = Task {
            let sink: DevelopProgressSink = { done, total in
                task.progress.totalUnitCount = Int64(max(total, 1))
                task.progress.completedUnitCount = Int64(done)
                task.updateTitle(
                    String(localized: "develop.bg.title"),
                    subtitle: String(localized: "develop.bg.subtitle \(done) \(total)")
                )
            }
            let ok = await (onBackgroundWake?(sink) ?? false)
            completion.report { task.setTaskCompleted(success: ok) }
        }
        task.expirationHandler = {
            work.cancel()
            completion.report { task.setTaskCompleted(success: false) }
        }
    }
}

/// 每个后台任务只上报一次完成：到期时立刻上报失败；被取消的泵随后真正收尾返回，
/// 其结果不再重复上报。到期回调在系统队列，工作收尾在主 Actor，故用锁而非 Actor 隔离。
/// background-processing skill：success / failure / cancellation 各路径恰好上报一次。
nonisolated final class BackgroundTaskCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var reported = false

    /// 首次调用执行 body 并返回 true；之后的调用不执行、返回 false。
    @discardableResult
    func report(_ body: () -> Void) -> Bool {
        lock.lock()
        let isFirst = !reported
        reported = true
        lock.unlock()
        if isFirst { body() }
        return isFirst
    }
}
