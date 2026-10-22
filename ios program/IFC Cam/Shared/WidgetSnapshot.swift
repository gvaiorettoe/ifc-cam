//
//  WidgetSnapshot.swift
//  IFC Cam / IFCWidgets 共享（同一文件编译进两个 target）
//
//  App Group 共享快照：主 App 写入（胶卷余量 + 冲扫进度），
//  Widget 小组件读取并渲染。文件级原子写入；读取失败回退 .empty。
//

import Foundation

nonisolated struct WidgetSnapshot: Codable, Sendable, Equatable {
    // 拍摄中卷（胶卷余量）
    var shootingRollName: String?
    var shootingShotCount: Int
    var shootingCapacity: Int
    // 冲扫进度（灵动岛/锁屏小组件）
    var developActive: Bool
    var developRollName: String?
    var developDone: Int
    var developTotal: Int
    var updatedAt: Date

    static let empty = WidgetSnapshot(
        shootingRollName: nil, shootingShotCount: 0, shootingCapacity: 0,
        developActive: false, developRollName: nil, developDone: 0, developTotal: 0,
        updatedAt: .distantPast
    )

    static let appGroupID = "group.top.ifccam.app.shared"
    static let fileName = "widget-snapshot.json"

    var shootingRemaining: Int { max(shootingCapacity - shootingShotCount, 0) }

    static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static func fileURL() -> URL? {
        containerURL()?.appendingPathComponent(fileName)
    }

    /// 原子写入（tmp + replace），App Group 容器不可用时静默失败（小组件保持旧数据）。
    func save() {
        guard let url = Self.fileURL(),
              let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load() -> WidgetSnapshot {
        guard let url = fileURL(),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
        else { return .empty }
        return snapshot
    }
}
