//
//  TripBookletFlowTests.swift
//  IFC CamTests
//
//  旅行小册 UI 入口与分享（任务 E）——引擎链路集成：
//  ① 真实 TripStore 夹具（临时目录）：成员照片（含手动指派优先/日期归入）→
//     makePDF → 多页 PDF 有效（CGPDFDocument 打开、页数 = 封面 + 逐日叙事页、非空）
//  ② 空旅行：noPhotos 明确错误（界面据此给文案，不产出空文件）
//  ③ 取图降采样：loadImage 长边 ≤ 720px（原图不读全分辨率；原图不动）
//  ④ 隐私不变式：PDF 是像素绘制产物，源图带 GPS 也不进入 PDF 文本层
//

import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import IFC_Cam

@Suite("旅行小册生成链路")
struct TripBookletFlowTests {

    private struct Rig {
        let root: URL
        let photoStore: PhotoStore
        let tripStore: TripStore
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-booklet-flow", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photoStore = try PhotoStore(directory: root)
        return try Rig(root: root, photoStore: photoStore, tripStore: TripStore(photoStore: photoStore))
    }

    private func cleanup(_ rig: Rig) {
        try? FileManager.default.removeItem(at: rig.root)
    }

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    /// 带 GPS 与地点名的照片（验证隐私不变式与地点行）。
    private func photo(_ rig: Rig, _ index: Int, at: Date, place: String? = nil) throws -> PhotoRecord {
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: nil, timestamp: at)
        let record = try rig.photoStore.savePhoto(
            data: TestImageFactory.makeHEIF(index: index), location: fix, takenAt: at)
        if let place {
            try rig.photoStore.updateLocationName(photoID: record.id, name: place)
        }
        return try #require(try rig.photoStore.photo(id: record.id))
    }

    // MARK: - ① 集成：真实 TripStore → 有效多页 PDF

    @Test("旅行成员（自动归入 + 手动补录）→ PDF：封面 + 逐日页，页数正确且可打开")
    func buildFromRealTripStore() async throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        // 旅行 7/10–7/12；day1 两张、day2 一张；区间外一张不入册；手动补录区间外一张
        let p1 = try photo(rig, 1, at: day(2026, 7, 10, 9), place: "昆明")
        let p2 = try photo(rig, 2, at: day(2026, 7, 10, 20), place: "昆明")
        let p3 = try photo(rig, 3, at: day(2026, 7, 11, 12), place: "大理")
        _ = try photo(rig, 4, at: day(2026, 8, 1, 12))           // 区间外：不入册
        let outside = try photo(rig, 5, at: day(2026, 6, 1, 12), place: "上海")  // 手动补录
        let trip = try rig.tripStore.createTrip(
            name: "云南", startDate: day(2026, 7, 10, 0), endDate: day(2026, 7, 12, 0))
        try rig.tripStore.include(photoID: outside.id, in: trip)

        let photos = try rig.tripStore.photos(in: trip)
        #expect(photos.map(\.id).sorted() == [p1.id, p2.id, p3.id, outside.id].sorted())

        let dayStyle = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "zh-Hans"))
        let url = try TripBookletBuilder.makePDF(
            photos: photos,
            photoStore: rig.photoStore,
            tripName: trip.name,
            dateRange: "2026-07-10 – 2026-07-12",
            dateLabel: { $0.formatted(dayStyle) },
            footer: { "\($0)/\($1)" }
        )
        defer { try? FileManager.default.removeItem(at: url) }

        let data = try Data(contentsOf: url)
        #expect(data.count > 10_000)  // 非空（含 4 张真实图）
        let document = try #require(CGPDFDocument(url as CFURL))
        // 封面 1 + 6/1（补录日 1 张）+ 7/10（2 张）+ 7/11（1 张）各 1 页 = 4 页
        #expect(document.numberOfPages == 4)
        // 隐私不变式：PDF 文本层不含 GPS 字样（像素绘制产物）
        let rawText = String(decoding: data, as: UTF8.self)
        #expect(!rawText.contains("GPS"))
        #expect(!rawText.contains("31.23"))
    }

    // MARK: - ② 空旅行

    @Test("空旅行：makePDF 抛 noPhotos，不产出文件")
    func emptyTrip() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let trip = try rig.tripStore.createTrip(
            name: "空旅行", startDate: day(2026, 7, 10, 0), endDate: day(2026, 7, 12, 0))
        let photos = try rig.tripStore.photos(in: trip)
        #expect(photos.isEmpty)
        #expect(throws: TripBookletFlowError.noPhotos) {
            try TripBookletBuilder.makePDF(
                photos: photos, photoStore: rig.photoStore,
                tripName: trip.name, dateRange: "-",
                dateLabel: { _ in "" }, footer: { _, _ in "" })
        }
    }

    // MARK: - ③ 降采样取图

    @Test("loadImage：长边 ≤720px（1920×1440 源图降到 720×540）；坏 id 回 nil")
    func loadImageDownsamples() throws {
        let rig = try makeRig()
        defer { cleanup(rig) }
        let record = try rig.photoStore.savePhoto(data: TestImageFactory.makeHEIF(index: 7), takenAt: day(2026, 7, 10))

        let image = try #require(TripBookletBuilder.loadImage(photoStore: rig.photoStore, id: record.id))
        #expect(image.size.width == 720 && image.size.height == 540)
        #expect(TripBookletBuilder.loadImage(photoStore: rig.photoStore, id: "不存在") == nil)
        // 原图不动
        #expect(try rig.photoStore.loadData(record) == TestImageFactory.makeHEIF(index: 7))
    }
}
