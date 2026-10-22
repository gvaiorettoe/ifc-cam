//
//  DevelopLiveActivityWidget.swift
//  IFCWidgets
//
//  冲扫进度 Live Activity（待办清单 阶段 2：灵动岛冲扫进度）：
//  锁屏横幅（卷名 + 进度条 + 张数）与灵动岛（紧凑/展开/极简三态）。
//  属性契约 DevelopActivityAttributes 与主 App 共享同一源码文件。
//

import ActivityKit
import SwiftUI
import WidgetKit

struct DevelopLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DevelopActivityAttributes.self) { context in
            // 锁屏 / 待机横幅
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("widget.developing", systemImage: "photo.stack")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("activity.progress \(context.state.done) \(context.state.total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(context.attributes.rollName)
                    .font(.headline)
                    .lineLimit(1)
                ProgressView(
                    value: Double(context.state.done),
                    total: Double(max(context.state.total, 1))
                )
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.6))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("widget.developing", systemImage: "photo.stack")
                        .font(.caption2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("activity.progress \(context.state.done) \(context.state.total)")
                        .font(.caption2.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.rollName)
                            .font(.caption)
                            .lineLimit(1)
                        ProgressView(
                            value: Double(context.state.done),
                            total: Double(max(context.state.total, 1))
                        )
                    }
                }
            } compactLeading: {
                Image(systemName: "photo.stack")
            } compactTrailing: {
                Text("activity.progress \(context.state.done) \(context.state.total)")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Text("\(context.state.done)/\(context.state.total)")
                    .font(.caption2.monospacedDigit())
            }
        }
    }
}
