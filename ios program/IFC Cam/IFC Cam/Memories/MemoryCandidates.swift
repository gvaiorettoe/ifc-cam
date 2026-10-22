//
//  MemoryCandidates.swift
//  IFC Cam
//
//  回忆候选生成（回忆六件套 ①）：纯函数、不占 MainActor。
//
//  两种候选：
//  - day：按日分组（口径同 MemoryGrouper/Web 基线：只收今天之前，组内新→旧）；
//  - onThisDay「那年今日」：N≥1 年前的同月同日拍过照片 → 每个当年年份一段。
//    日期数学全部走同一 Calendar 的 dateComponents（时区安全）；
//    闰日规则：严格同月同日——2/29 的照片只在 2/29 浮现，非闰年不提前/不推后。
//
//  候选只含 id/标题/成员 id；物化与用户状态位（seenAt/isSaved）由 MemoryStore 负责。
//  决策 #30：输入池由调用方保证只含可见内容（普通模式照片 + 已成片卷照片）。
//

import Foundation

/// 一段回忆候选（物化前）。
struct MemoryCandidate: Equatable, Sendable {
    enum Kind: String, Sendable {
        case day        // 按日分组
        case onThisDay  // 那年今日
    }

    /// 稳定 ID："day:YYYY-MM-DD" / "otd:YYYY-MM-DD"（当年锚日，当地日历）。
    let id: String
    let kind: Kind
    /// 锚日（该日历日起点），用于标题与排序。
    let day: Date
    /// 成员照片 id（新→旧）。测试可调整成员后重喂物化。
    var photoIDs: [String]
}

enum MemoryCandidates {

    // MARK: - 按日分组（与 MemoryGrouper 同口径，id 一致）

    static func dayGroups(
        photos: [PhotoRecord],
        today: Date = .now,
        calendar: Calendar = .current
    ) -> [MemoryCandidate] {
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
            return MemoryCandidate(
                id: identifier(prefix: "day", for: day, calendar: calendar),
                kind: .day, day: day, photoIDs: members.map(\.id)
            )
        }
    }

    // MARK: - 那年今日（N≥1 年前同月同日）

    /// 对每个早于今年的年份：若当年存在与今天同月同日拍摄的照片，成一段候选。
    /// 拍摄时间取 takenAt（W6 真实拍摄时间），无则回退落库时间 createdAt；
    /// 严格同月同日（闰日 2/29 只在 2/29 浮现）；今天拍的照片不进（与 day 口径一致）。
    static func onThisDay(
        photos: [PhotoRecord],
        today: Date = .now,
        calendar: Calendar = .current
    ) -> [MemoryCandidate] {
        let todayComponents = calendar.dateComponents([.year, .month, .day], from: today)
        guard let todayYear = todayComponents.year,
              let todayMonth = todayComponents.month,
              let todayDay = todayComponents.day else { return [] }
        let startOfToday = calendar.startOfDay(for: today)

        var byYear: [Int: [PhotoRecord]] = [:]
        for photo in photos {
            let taken = photo.takenAt ?? photo.createdAt
            guard taken < startOfToday else { continue }
            let c = calendar.dateComponents([.year, .month, .day], from: taken)
            guard let year = c.year, year < todayYear,
                  c.month == todayMonth, c.day == todayDay else { continue }
            byYear[year, default: []].append(photo)
        }

        return byYear.keys.sorted(by: >).compactMap { year in
            guard let anchor = calendar.date(from: DateComponents(year: year, month: todayMonth, day: todayDay))
            else { return nil }
            let members = (byYear[year] ?? []).sorted {
                let lt = $0.takenAt ?? $0.createdAt
                let rt = $1.takenAt ?? $1.createdAt
                return (lt, $0.id) > (rt, $1.id)
            }
            return MemoryCandidate(
                id: identifier(prefix: "otd", for: anchor, calendar: calendar),
                kind: .onThisDay, day: anchor, photoIDs: members.map(\.id)
            )
        }
    }

    private static func identifier(prefix: String, for day: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        return String(
            format: "%@:%04d-%02d-%02d", prefix,
            components.year ?? 0, components.month ?? 0, components.day ?? 0
        )
    }
}
