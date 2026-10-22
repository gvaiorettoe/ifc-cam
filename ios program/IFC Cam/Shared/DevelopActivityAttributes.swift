//
//  DevelopActivityAttributes.swift
//  IFC Cam / IFCWidgets 共享（同一文件编译进两个 target）
//
//  冲扫进度灵动岛 Live Activity 的属性契约（待办清单 阶段 2：灵动岛冲扫进度）。
//  App 侧经 DevelopActivityController 发起/更新/结束；Widget 扩展渲染锁屏与灵动岛。
//

import ActivityKit
import Foundation

public struct DevelopActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var done: Int
        public var total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    /// 冲扫中的卷名（创建时固定；进度走 ContentState）。
    public var rollName: String

    public init(rollName: String) {
        self.rollName = rollName
    }
}
