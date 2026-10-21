//
//  MemoryGrouperTests.swift
//  IFC Cam
//
//  回忆按日分组：对齐 Web 基线 app/api/memories.py（by_day + 今天之前）。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("回忆按日分组")
struct MemoryGrouperTests {
    /// 固定时区，避免分组结果受运行环境影响。
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    private func record(_ id: String, year: Int, month: Int, day: Int, hour: Int = 12) -> PhotoRecord {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
        return PhotoRecord(
            id: id,
            fileName: "\(id).heic",
            createdAt: date,
            byteSize: 1,
            sha256: id,
            orientation: 1,
            width: 4,
            height: 4,
            renderEVBias: 0,
            filmSimID: nil
        )
    }

    private var referenceToday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 10)) ?? .now
    }

    @Test("今天之前按日历日分组：组间倒序、组内新到旧、封面为最新一张")
    func groupsByCalendarDay() {
        let photos = [
            record("a", year: 2026, month: 10, day: 20, hour: 9),
            record("b", year: 2026, month: 10, day: 19, hour: 18),
            record("c", year: 2026, month: 10, day: 20, hour: 21),
        ]
        let groups = MemoryGrouper.groups(from: photos, today: referenceToday, calendar: calendar)
        #expect(groups.map(\.id) == ["day:2026-10-20", "day:2026-10-19"])
        #expect(groups[0].photos.map(\.id) == ["c", "a"])
        #expect(groups[1].photos.map(\.id) == ["b"])
        #expect(groups[0].photos.first?.id == "c")
    }

    @Test("今天拍摄的照片不进入回忆（Web 基线）")
    func excludesPhotosTakenToday() {
        let photos = [
            record("yesterday", year: 2026, month: 10, day: 20, hour: 23),
            record("today", year: 2026, month: 10, day: 21, hour: 8),
        ]
        let groups = MemoryGrouper.groups(from: photos, today: referenceToday, calendar: calendar)
        #expect(groups.map(\.id) == ["day:2026-10-20"])
        #expect(groups[0].photos.map(\.id) == ["yesterday"])
    }

    @Test("空库与只有今天的照片都得不到回忆")
    func emptyInputs() {
        #expect(MemoryGrouper.groups(from: [], today: referenceToday, calendar: calendar).isEmpty)
        let onlyToday = [record("d", year: 2026, month: 10, day: 21, hour: 8)]
        #expect(MemoryGrouper.groups(from: onlyToday, today: referenceToday, calendar: calendar).isEmpty)
    }

    @Test("午夜前后的照片分属不同日历日")
    func midnightBoundary() {
        let photos = [
            record("before", year: 2026, month: 10, day: 19, hour: 23),
            record("after", year: 2026, month: 10, day: 20, hour: 1),
        ]
        let groups = MemoryGrouper.groups(from: photos, today: referenceToday, calendar: calendar)
        #expect(groups.map(\.id) == ["day:2026-10-20", "day:2026-10-19"])
    }
}
