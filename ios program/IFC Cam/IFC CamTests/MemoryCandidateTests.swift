//
//  MemoryCandidateTests.swift
//  IFC CamTests
//
//  回忆六件套 ①：「那年今日」候选生成（纯函数）。
//  ① N≥1 年前同月同日成段，按年份倒序；② 闰日严格同月同日（2/29 只在 2/29 浮现）；
//  ③ 时区安全（同一时刻在不同 Calendar 下各自归当地日历日）；④ 今天/未来照片不进；
//  ⑤ 拍摄时间取 takenAt、无则 createdAt；⑥ day 候选与 MemoryGrouper 基线同口径。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("那年今日候选生成")
struct MemoryCandidateTests {

    private func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    private func date(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func photo(_ id: String, at: Date, takenAt: Date? = nil) -> PhotoRecord {
        PhotoRecord(
            id: id, fileName: "\(id).heic", createdAt: at, takenAt: takenAt,
            byteSize: 1, sha256: id, orientation: 1, width: 4, height: 4,
            renderEVBias: 0, filmSimID: nil
        )
    }

    @Test("N 年前同月同日：两段（去年/三年前）各成一段，年份倒序，成员新→旧")
    func multipleYearsBack() {
        let cal = calendar("Asia/Shanghai")
        let today = date(cal, 2026, 10, 22, 10)
        let photos = [
            photo("a", at: date(cal, 2025, 10, 22, 9)),    // 1 年前
            photo("b", at: date(cal, 2023, 10, 22, 20)),   // 3 年前
            photo("c", at: date(cal, 2025, 10, 22, 18)),   // 1 年前（同日更晚）
            photo("d", at: date(cal, 2025, 10, 21, 12)),   // 前一天：不算
        ]
        let candidates = MemoryCandidates.onThisDay(photos: photos, today: today, calendar: cal)
        #expect(candidates.map(\.id) == ["otd:2025-10-22", "otd:2023-10-22"])
        #expect(candidates[0].photoIDs == ["c", "a"])  // 组内新→旧
        #expect(candidates[1].photoIDs == ["b"])
    }

    @Test("闰日严格同月同日：2/29 照片只在 2/29 浮现；非闰年 2/28 不浮现")
    func leapDayStrict() {
        let cal = calendar("Asia/Shanghai")
        let leapPhoto = photo("leap", at: date(cal, 2024, 2, 29, 12))
        // 2028 是闰年：浮现
        #expect(MemoryCandidates.onThisDay(
            photos: [leapPhoto], today: date(cal, 2028, 2, 29, 10), calendar: cal
        ).map(\.id) == ["otd:2024-02-29"])
        // 2027 非闰年 2/28：不浮现
        #expect(MemoryCandidates.onThisDay(
            photos: [leapPhoto], today: date(cal, 2027, 2, 28, 10), calendar: cal
        ).isEmpty)
        // 2/28 照片在闰年 2/28 正常浮现
        let plain = photo("plain", at: date(cal, 2023, 2, 28, 12))
        #expect(MemoryCandidates.onThisDay(
            photos: [plain], today: date(cal, 2024, 2, 28, 10), calendar: cal
        ).count == 1)
    }

    @Test("时区：同一时刻按各 Calendar 当地日历日归组（上海 10/22 早 6 点 = 纽约 10/21）")
    func timezoneSafe() {
        let shanghai = calendar("Asia/Shanghai")
        let newYork = calendar("America/New_York")
        let instant = date(shanghai, 2025, 10, 22, 6)   // = 纽约 2025-10-21 18:00
        let photos = [photo("tz", at: instant)]
        // 上海今天 2026-10-22：同月同日 → 浮现
        #expect(MemoryCandidates.onThisDay(
            photos: photos, today: date(shanghai, 2026, 10, 22, 10), calendar: shanghai
        ).count == 1)
        // 纽约今天 2026-10-22：该照片在当地是 10/21 → 不浮现
        #expect(MemoryCandidates.onThisDay(
            photos: photos, today: date(newYork, 2026, 10, 22, 10), calendar: newYork
        ).isEmpty)
    }

    @Test("今天与未来照片不进候选；拍摄时间取 takenAt 优先于 createdAt")
    func todayExcludedAndTakenAtPreferred() {
        let cal = calendar("Asia/Shanghai")
        let today = date(cal, 2026, 10, 22, 10)
        let photos = [
            photo("today", at: date(cal, 2026, 10, 22, 8)),     // 今天：不进
            photo("future", at: date(cal, 2027, 10, 22, 8)),    // 未来：不进
            // createdAt 在今天，但 takenAt 在去年今日 → 应进（拍摄时间优先）
            photo("taken", at: today, takenAt: date(cal, 2025, 10, 22, 15)),
        ]
        let candidates = MemoryCandidates.onThisDay(photos: photos, today: today, calendar: cal)
        #expect(candidates.map(\.id) == ["otd:2025-10-22"])
        #expect(candidates[0].photoIDs == ["taken"])
    }

    @Test("day 候选与 MemoryGrouper 基线同口径：同日同序同成员")
    func dayParity() {
        let cal = calendar("Asia/Shanghai")
        let today = date(cal, 2026, 10, 22, 10)
        let photos = [
            photo("a", at: date(cal, 2026, 10, 20, 9)),
            photo("b", at: date(cal, 2026, 10, 20, 21)),
            photo("c", at: date(cal, 2026, 10, 19, 12)),
            photo("d", at: today),  // 今天：不进
        ]
        let candidates = MemoryCandidates.dayGroups(photos: photos, today: today, calendar: cal)
        let groups = MemoryGrouper.groups(from: photos, today: today, calendar: cal)
        #expect(candidates.map(\.id) == groups.map(\.id))
        #expect(candidates.map(\.photoIDs) == groups.map { $0.photos.map(\.id) })
    }
}
