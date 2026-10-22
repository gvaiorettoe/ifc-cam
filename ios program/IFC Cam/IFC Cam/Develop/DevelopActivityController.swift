//
//  DevelopActivityController.swift
//  IFC Cam
//
//  冲扫进度灵动岛 Live Activity 的 App 侧驱动（待办清单 阶段 2：灵动岛冲扫进度）。
//  DevelopCenter 泵的进度经 DevelopActivityDriving 协议下发，测试用假驱动断言调用序列；
//  ActivityKit 实现只在 iOS 16.1+ 且用户开启 Live Activity 时生效，其余情况静默不发起。
//

import ActivityKit
import Foundation

/// 灵动岛驱动抽象。
protocol DevelopActivityDriving: Sendable {
    func start(rollName: String, total: Int)
    func update(done: Int, total: Int)
    func end(done: Int, total: Int)
}

/// ActivityKit 实现：一次冲扫一个活动，进度按帧推进，收尾保留最终态由系统自然消退。
final class LiveDevelopActivityDriver: DevelopActivityDriving {
    private var activity: Activity<DevelopActivityAttributes>?

    func start(rollName: String, total: Int) {
        guard #available(iOS 16.1, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        endExisting()
        let attributes = DevelopActivityAttributes(rollName: rollName)
        let state = DevelopActivityAttributes.ContentState(done: 0, total: max(total, 1))
        activity = try? Activity<DevelopActivityAttributes>.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil)
        )
    }

    func update(done: Int, total: Int) {
        guard #available(iOS 16.1, *), let activity else { return }
        let state = DevelopActivityAttributes.ContentState(done: done, total: max(total, 1))
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    func end(done: Int, total: Int) {
        guard #available(iOS 16.1, *), let activity else { return }
        let state = DevelopActivityAttributes.ContentState(done: done, total: max(total, 1))
        self.activity = nil
        Task {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .default)
        }
    }

    /// 重入先收尾旧活动，避免灵动岛堆叠。
    private func endExisting() {
        guard #available(iOS 16.1, *), let current = activity else { return }
        activity = nil
        Task { await current.end(dismissalPolicy: .immediate) }
    }
}
