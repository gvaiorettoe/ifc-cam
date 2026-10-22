//
//  DevelopNotifier.swift
//  IFC Cam
//
//  冲扫完成本地通知（待办清单 阶段 2：冲扫完成本地通知）：
//  - 内容组装为纯函数 DevelopNotificationContent.make，五语言文案在 Localizable.xcstrings；
//  - 投递薄封装 UNUserNotificationCenter，经 DevelopNotifying 协议注入，测试用假通知器断言；
//  - 权限在首次发起冲扫时按场景申请（develop.notify.*），未授权时静默跳过，不打扰。
//

import Foundation
import UserNotifications

/// 一次冲扫任务的收尾结果（通知内容的数据源）。
struct DevelopCompletion: Sendable, Equatable {
    let rollName: String
    let total: Int
    let doneCount: Int
    let failedCount: Int
}

/// 通知文案组装（纯函数，便于五语言与参数拼接测试）。
enum DevelopNotificationContent {
    static func make(for completion: DevelopCompletion) -> (title: String, body: String) {
        let title = String(localized: "develop.notify.doneTitle")
        let body: String
        if completion.failedCount > 0 {
            body = String(localized: "develop.notify.doneBodyFailed \(completion.rollName) \(completion.doneCount) \(completion.failedCount)")
        } else {
            body = String(localized: "develop.notify.doneBody \(completion.rollName) \(completion.doneCount)")
        }
        return (title, body)
    }
}

/// 通知投递抽象——UNUserNotificationCenter 无法在单元测试断言，经协议注入假实现。
protocol DevelopNotifying: Sendable {
    func requestPermissionIfNeeded() async
    func notify(_ completion: DevelopCompletion) async
}

struct UserNotificationDevelopNotifier: DevelopNotifying {
    let center: UNUserNotificationCenter

    /// 按场景申请：首次发起冲扫时调用；已决定（允许/拒绝）则不重复弹窗。
    func requestPermissionIfNeeded() async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// 未授权时静默跳过（冲扫本身不受影响，下次进 App 仍可见结果）。
    func notify(_ completion: DevelopCompletion) async {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let (title, body) = DevelopNotificationContent.make(for: completion)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "develop-done-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
