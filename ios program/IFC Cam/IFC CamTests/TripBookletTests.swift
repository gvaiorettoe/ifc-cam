//
//  TripBookletTests.swift
//  IFC CamTests
//
//  旅拍与旅行小册（决策 #6 / 待办 D8）：
//  ① 旅行 CRUD——创建（日期按日历日归一）、改名、删除后手动指派回自动
//  ② 自动归入——期内照片进、期外不进，含首尾两天
//  ③ 手动补录/移出——期外照片补录进、期内照片移出不进、恢复自动
//  ④ 排版模型——封面 + 按日分页（单日超页 4+1 续页、两日不混排）、地点行取前三处
//  ⑤ PDF 渲染——封面 + 2 天 5 张共 3 页，文件存在、页数正确；空册抛 noPages
//

import CoreGraphics
import Foundation
import GRDB
import Testing
import UIKit
@testable import IFC_Cam

@Suite("旅行小册：旅拍成员与排版输出")
struct TripBookletTests {

    private func makeStores() throws -> (root: URL, photos: PhotoStore, trips: TripStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-trip", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photos = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let trips = try TripStore(photoStore: photos)
        return (root, photos, trips)
    }

    /// 存一张照片并把拍摄时间改到指定日期（trip 自动归入按 createdAt）。
    private func savePhoto(_ store: PhotoStore, index: Int, on day: Date) throws -> PhotoRecord {
        let record = try store.savePhoto(data: TestImageFactory.makeHEIF(index: index))
        try store.dbPool.write { db in
            try db.execute(sql: "UPDATE photos SET createdAt = ? WHERE id = ?",
                           arguments: [day, record.id])
        }
        var changed = record
        changed.createdAt = day
        return changed
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        var c = DateComponents(year: y, month: m, day: d, hour: hour)
        c.timeZone = .current
        return Calendar.current.date(from: c)!
    }

    // MARK: - ① CRUD

    @Test("旅行 CRUD：日期归一、改名、删除后手动指派回自动")
    func tripCRUD() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        let trip = try trips.createTrip(name: "北疆行", startDate: day(2026, 7, 1), endDate: day(2026, 7, 5))
        #expect(trip.startDate == Calendar.current.startOfDay(for: day(2026, 7, 1)))

        // 期外照片手动补录 → 删除旅行后回自动（不再属于它）
        let outside = try savePhoto(photos, index: 1, on: day(2026, 8, 1))
        try trips.include(photoID: outside.id, in: trip)
        #expect(try trips.photos(in: trip).map(\.id) == [outside.id])
        try trips.deleteTrip(id: trip.id)
        let recreated = try trips.createTrip(name: "北疆行", startDate: day(2026, 7, 1), endDate: day(2026, 7, 5))
        #expect(try trips.photos(in: recreated).isEmpty)

        // 改名 + 非法区间
        try trips.renameTrip(id: recreated.id, name: "南疆行",
                             startDate: day(2026, 7, 2), endDate: day(2026, 7, 6))
        #expect(try trips.trips().first?.name == "南疆行")
        #expect(throws: TripStoreError.invalidDateRange) {
            _ = try trips.createTrip(name: "倒卷", startDate: day(2026, 7, 5), endDate: day(2026, 7, 1))
        }
    }

    // MARK: - ② 自动归入

    @Test("自动归入：期内进、期外不进，含首尾两天")
    func autoMembership() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        let trip = try trips.createTrip(name: "周末", startDate: day(2026, 7, 4), endDate: day(2026, 7, 5))
        let first = try savePhoto(photos, index: 1, on: day(2026, 7, 4, hour: 9))    // 首日上午
        let last = try savePhoto(photos, index: 2, on: day(2026, 7, 5, hour: 23))   // 尾日深夜
        _ = try savePhoto(photos, index: 3, on: day(2026, 7, 6))                    // 期外
        _ = try savePhoto(photos, index: 4, on: day(2026, 7, 3))                    // 期外

        #expect(try trips.photos(in: trip).map(\.id) == [first.id, last.id])
    }

    // MARK: - ③ 手动补录/移出

    @Test("手动补录/移出/恢复自动")
    func manualMembership() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        let trip = try trips.createTrip(name: "旅途", startDate: day(2026, 7, 4), endDate: day(2026, 7, 5))
        let inside = try savePhoto(photos, index: 1, on: day(2026, 7, 4))
        let outside = try savePhoto(photos, index: 2, on: day(2026, 8, 1))

        // 补录期外
        try trips.include(photoID: outside.id, in: trip)
        #expect(try trips.photos(in: trip).map(\.id).sorted() == [inside.id, outside.id].sorted())

        // 移出期内照片：即使在日期范围内也不再进
        try trips.exclude(photoID: inside.id)
        #expect(try trips.photos(in: trip).map(\.id) == [outside.id])

        // 恢复自动：回到日期规则
        try trips.resetToAuto(photoID: inside.id)
        #expect(try trips.photos(in: trip).map(\.id).sorted() == [inside.id, outside.id].sorted())
    }

    // MARK: - ④ 排版模型

    @Test("排版：封面 + 按日分页（单日 4+1 续页、两日不混排）、地点行取前三处")
    func layoutModel() {
        let groups = [
            TripDayGroup(dateLabel: "7月4日", placeLabel: "喀纳斯", photoIDs: ["p1", "p2", "p3", "p4", "p5"]),
            TripDayGroup(dateLabel: "7月5日", placeLabel: "禾木", photoIDs: ["p6", "p7"]),
            TripDayGroup(dateLabel: "7月6日", placeLabel: "喀纳斯", photoIDs: ["p8"]),
            TripDayGroup(dateLabel: "7月7日", placeLabel: "乌鲁木齐", photoIDs: ["p9"]),
            TripDayGroup(dateLabel: "7月8日", placeLabel: "吐鲁番", photoIDs: ["p10"]),
        ]
        let pages = TripBookletLayout.pages(tripName: "北疆行", dateRange: "7月4日 – 7月8日", dayGroups: groups)

        // 封面：标题/日期区间/地点行（前三处不同名，喀纳斯不重复）
        guard case .cover(let title, let range, let placeLine) = pages.first else {
            Issue.record("首页应为封面")
            return
        }
        #expect(title == "北疆行")
        #expect(range == "7月4日 – 7月8日")
        #expect(placeLine == "喀纳斯 · 禾木 · 乌鲁木齐")

        // 分页：1 封面 + 4+1（7月4日两页）+ 1 + 1 + 1 + 1 = 7
        #expect(pages.count == 7)
        guard case .day(_, _, let firstDayIDs, let idx1, let cnt1) = pages[1],
              case .day(_, _, let secondDayIDs, let idx2, _) = pages[2] else {
            Issue.record("第 2/3 页应为叙事页")
            return
        }
        #expect(firstDayIDs == ["p1", "p2", "p3", "p4"])
        #expect(secondDayIDs == ["p5"])
        #expect(idx1 == 1 && cnt1 == 2 && idx2 == 2)
        // 7月5日两张同页不混 7月4日
        guard case .day(let label3, _, let ids3, _, _) = pages[3] else {
            Issue.record("第 4 页应为叙事页")
            return
        }
        #expect(label3 == "7月5日")
        #expect(ids3 == ["p6", "p7"])
    }

    @Test("按日分组：同日合并、地点名取当日首个非空")
    func dayGrouping() throws {
        let (root, photos, _) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try savePhoto(photos, index: 1, on: day(2026, 7, 4, hour: 9))
        let b = try savePhoto(photos, index: 2, on: day(2026, 7, 4, hour: 20))
        let c = try savePhoto(photos, index: 3, on: day(2026, 7, 5))
        try photos.updateLocationName(photoID: b.id, name: "喀纳斯")

        // 从库内重取（内存中的 record 副本不含刚写入的地点名）
        let stored = try photos.allPhotos()
        let groups = TripBookletLayout.dayGroups(for: stored.reversed()) { date in
            "D\(Calendar.current.component(.day, from: date))"
        }
        #expect(groups.count == 2)
        #expect(groups[0].photoIDs == [a.id, b.id])      // 当日按时间升序
        #expect(groups[0].placeLabel == "喀纳斯")
        #expect(groups[1].photoIDs == [c.id])
    }

    // MARK: - ⑤ PDF 渲染

    @Test("PDF：封面 + 2 天 5 张共 3 页；空册抛 noPages")
    func pdfRendering() throws {
        let (root, photos, _) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        var records: [PhotoRecord] = []
        for i in 1...5 {
            records.append(try savePhoto(photos, index: i, on: i <= 3 ? day(2026, 7, 4) : day(2026, 7, 5)))
        }
        let groups = TripBookletLayout.dayGroups(for: records) { _ in "某日" }
        let pages = TripBookletLayout.pages(tripName: "小册验证", dateRange: "7月4日 – 7月5日", dayGroups: groups)
        #expect(pages.count == 3)

        let output = root.appendingPathComponent("booklet.pdf")
        try TripBookletRenderer.render(
            pages: pages,
            footer: { page, total in "\(page) / \(total)" },
            loadImage: { id in
                (try? photos.photo(id: id)).flatMap { try? photos.loadData($0) }.flatMap { UIImage(data: $0) }
            },
            to: output
        )

        #expect(FileManager.default.fileExists(atPath: output.path))
        let data = try Data(contentsOf: output)
        #expect(data.count > 0)
        let provider = CGDataProvider(data: data as CFData)!
        let pdf = CGPDFDocument(provider)!
        #expect(pdf.numberOfPages == 3)

        #expect(throws: TripBookletError.noPages) {
            try TripBookletRenderer.render(pages: [], footer: { _, _ in "" }, loadImage: { _ in nil },
                                           to: root.appendingPathComponent("empty.pdf"))
        }
    }
}
