//
//  MemoryGroup.swift
//  IFC Cam
//
//  回忆：Web 基线 app/api/memories.py 的原生落地。
//  原生端先只实现「按日分组」基线（place/album/trip/moment 待数据层就绪后补）：
//  只收今天之前拍摄的照片，按当地日历日分组，组间日期倒序，组内照片新→旧。
//  纯函数、不占 MainActor，供首页回忆卡与回忆列表共用同一份口径。
//

import Foundation

/// 一段按日分组的回忆。
struct MemoryGroup: Identifiable {
    /// 稳定 ID："day:YYYY-MM-DD"（当地日历），与 Web 的 `day:<date>` 键一致。
    let id: String
    /// 当地日历日的起点，用于标题格式化与排序。
    let day: Date
    /// 组内照片，新→旧；第一张即封面。
    let photos: [PhotoRecord]
}

enum MemoryGrouper {
    /// Web 基线（_collect / by_day）：今天之前拍摄的照片才进入回忆；
    /// 按日历日分组，组间倒序，组内新→旧。
    static func groups(
        from photos: [PhotoRecord],
        today: Date = .now,
        calendar: Calendar = .current
    ) -> [MemoryGroup] {
        let startOfToday = calendar.startOfDay(for: today)
        var byDay: [Date: [PhotoRecord]] = [:]
        for photo in photos {
            let day = calendar.startOfDay(for: photo.createdAt)
            guard day < startOfToday else { continue }
            byDay[day, default: []].append(photo)
        }
        return byDay.keys.sorted(by: >).map { day in
            let members = (byDay[day] ?? []).sorted {
                ($0.createdAt, $0.id) > ($1.createdAt, $1.id)
            }
            return MemoryGroup(id: identifier(for: day, calendar: calendar), day: day, photos: members)
        }
    }

    private static func identifier(for day: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        return String(
            format: "day:%04d-%02d-%02d",
            components.year ?? 0, components.month ?? 0, components.day ?? 0
        )
    }
}
