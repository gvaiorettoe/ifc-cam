//
//  FilmStatusWidget.swift
//  IFCWidgets
//
//  胶卷余量小组件（待办清单 阶段 2：WidgetKit 胶卷余量，首页 + 锁屏）。
//  数据源为 App Group 快照（WidgetSnapshot，主 App 在卷状态/冲扫进度变化时写入）；
//  冲扫进行中时优先展示冲扫进度，否则展示拍摄中卷余量。
//

import SwiftUI
import WidgetKit

private struct FilmStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct FilmStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> FilmStatusEntry {
        FilmStatusEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (FilmStatusEntry) -> Void) {
        completion(FilmStatusEntry(date: .now, snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FilmStatusEntry>) -> Void) {
        let now = Date.now
        let entry = FilmStatusEntry(date: now, snapshot: WidgetSnapshot.load())
        // 快照变化时主 App 会 reloadAllTimelines；这里的每小时条目只是兜底。
        let next = now.addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct FilmStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "top.ifccam.app.widget.filmStatus",
            provider: FilmStatusProvider()
        ) { entry in
            FilmStatusWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(Text("widget.appName"))
        .description(Text("widget.remaining 0 0"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct FilmStatusWidgetView: View {
    let snapshot: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if snapshot.developActive {
            developView
        } else if snapshot.shootingRollName != nil {
            shootingView
        } else {
            emptyView
        }
    }

    private var developView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("widget.developing", systemImage: "photo.stack")
                .font(.caption.weight(.medium))
            Text(snapshot.developRollName ?? "")
                .font(family == .accessoryRectangular ? .caption : .headline)
                .lineLimit(1)
            ProgressView(
                value: Double(snapshot.developDone),
                total: Double(max(snapshot.developTotal, 1))
            )
            Text("widget.remaining \(snapshot.developDone) \(snapshot.developTotal)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shootingView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("widget.appName", systemImage: "film.stack")
                .font(.caption.weight(.medium))
            Text(snapshot.shootingRollName ?? "")
                .font(family == .accessoryRectangular ? .caption : .headline)
                .lineLimit(1)
            Text("widget.remaining \(snapshot.shootingRemaining) \(snapshot.shootingCapacity)")
                .font(family == .accessoryRectangular ? .caption2 : .title3.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("widget.appName", systemImage: "film.stack")
                .font(.caption.weight(.medium))
            Text("widget.noRoll")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
