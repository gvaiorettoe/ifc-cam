//
//  TripSuggestionTests.swift
//  IFC CamTests
//
//  旅行智能检测建议（决策 #6，2026-10-21 实施）：
//  ① 聚类边界——相邻时间差 24h 归入 / 25h 分簇；与簇中心距离 100km 内归入 / 超出分簇
//  ② 候选条件——跨 ≥2 日历日、≥5 张、距常驻地 ≥100km，各自通过与不通过
//  ③ 重叠排除——与现有旅行日期区间（含首尾两天）重叠不生成建议
//  ④ 建议内容——最高频地点名、起止日历日归一、簇指纹稳定且随首张照片变化
//  ⑤ 不参与检测——无 GPS / 手动移出（trip_id 空串）/ 已指派旅行的照片；移出照片仍计入常驻地
//  ⑥ 持久层——拒绝后不再重提（指纹落库）、重复拒绝幂等、接受建旅行后自动归入生效、空库不崩
//

import Foundation
import GRDB
import Testing
@testable import IFC_Cam

@Suite("旅行智能检测建议：聚类、候选与拒绝持久化")
struct TripSuggestionTests {

    // 常驻地：上海；异地：约 800km 外的 (24.0, 102.0)。纬度 1° ≈ 111.195km。
    private let homeLat = 31.23, homeLon = 121.47
    private let awayLat = 24.0, awayLon = 102.0
    private let thresholds = TripSuggestionThresholds()

    private var now: Date { day(2026, 7, 20) }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        var c = DateComponents(year: y, month: m, day: d, hour: hour)
        c.timeZone = .current
        return Calendar.current.date(from: c)!
    }

    private func photo(_ id: String, _ date: Date, lat: Double? = nil, lon: Double? = nil,
                       place: String? = nil, tripID: String? = nil) -> TripDetectionPhoto {
        TripDetectionPhoto(id: id, createdAt: date, latitude: lat, longitude: lon,
                           locationName: place, tripID: tripID)
    }

    /// 近 30 天窗口内常驻地 6 张（2026-07-01～07-03 每日两张）。
    private func homePhotos(tripID: String? = nil) -> [TripDetectionPhoto] {
        (0..<6).map {
            photo("h\($0)", day(2026, 7, 1 + $0 / 2, hour: $0.isMultiple(of: 2) ? 9 : 18),
                  lat: homeLat, lon: homeLon, place: "上海", tripID: tripID)
        }
    }

    /// 异地 5 张（2026-07-10～07-12，相邻间隔 ≤17h）：地点名 昆明 ×3、大理 ×2。
    private func awayPhotos() -> [TripDetectionPhoto] {
        [
            photo("a1", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon, place: "昆明"),
            photo("a2", day(2026, 7, 10, hour: 18), lat: awayLat, lon: awayLon, place: "昆明"),
            photo("a3", day(2026, 7, 11, hour: 10), lat: awayLat, lon: awayLon, place: "昆明"),
            photo("a4", day(2026, 7, 11, hour: 19), lat: awayLat, lon: awayLon, place: "大理"),
            photo("a5", day(2026, 7, 12, hour: 12), lat: awayLat, lon: awayLon, place: "大理"),
        ]
    }

    private func suggest(_ photos: [TripDetectionPhoto], trips: [Trip] = []) -> [TripSuggestion] {
        TripSuggestionEngine.suggestions(photos: photos, trips: trips, now: now)
    }

    // MARK: - ① 聚类边界

    @Test("聚类边界：相邻时间差恰好 24h 归入同簇，25h 分簇")
    func clusterBoundaryTimeGap() {
        let a = photo("a", day(2026, 7, 10, hour: 12), lat: awayLat, lon: awayLon)
        let gap24h = photo("b", day(2026, 7, 11, hour: 12), lat: awayLat, lon: awayLon)
        let gap25h = photo("c", day(2026, 7, 11, hour: 13), lat: awayLat, lon: awayLon)

        #expect(TripSuggestionEngine.cluster([a, gap24h], thresholds: thresholds).count == 1)
        #expect(TripSuggestionEngine.cluster([a, gap25h], thresholds: thresholds).count == 2)
    }

    @Test("聚类边界：与簇中心距离 100km 内归入同簇，超出分簇")
    func clusterBoundaryDistance() {
        // 距离基准：纬度 0.8° ≈ 88.96km，1.0° ≈ 111.19km
        #expect(TripSuggestionEngine.distanceKm((24.0, 102.0), (24.8, 102.0)) > 88)
        #expect(TripSuggestionEngine.distanceKm((24.0, 102.0), (24.8, 102.0)) < 90)
        #expect(TripSuggestionEngine.distanceKm((24.0, 102.0), (25.0, 102.0)) > 110)
        #expect(TripSuggestionEngine.distanceKm((24.0, 102.0), (25.0, 102.0)) < 112)

        func threeBase() -> [TripDetectionPhoto] {
            [
                photo("b1", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon),
                photo("b2", day(2026, 7, 10, hour: 10), lat: awayLat, lon: awayLon),
                photo("b3", day(2026, 7, 10, hour: 11), lat: awayLat, lon: awayLon),
            ]
        }
        let within = photo("near", day(2026, 7, 10, hour: 12), lat: 24.8, lon: awayLon)
        let beyond = photo("far", day(2026, 7, 10, hour: 12), lat: 25.0, lon: awayLon)

        #expect(TripSuggestionEngine.cluster(threeBase() + [within], thresholds: thresholds).first?.count == 4)
        #expect(TripSuggestionEngine.cluster(threeBase() + [beyond], thresholds: thresholds).count == 2)
    }

    // MARK: - ② 候选条件

    @Test("候选条件·跨日历日：5 张同日不出建议，跨 2 天才出")
    func candidateSpanDays() {
        let sameDay = (0..<5).map {
            photo("s\($0)", day(2026, 7, 10, hour: 8 + $0 * 2), lat: awayLat, lon: awayLon)
        }
        #expect(suggest(homePhotos() + sameDay).isEmpty)

        var twoDays = sameDay
        twoDays[4] = photo("s4", day(2026, 7, 11, hour: 12), lat: awayLat, lon: awayLon)
        #expect(suggest(homePhotos() + twoDays).count == 1)
    }

    @Test("候选条件·照片数：4 张不出建议，5 张出")
    func candidatePhotoCount() {
        #expect(suggest(homePhotos() + Array(awayPhotos().prefix(4))).isEmpty)
        #expect(suggest(homePhotos() + awayPhotos()).count == 1)
    }

    @Test("候选条件·距常驻地：约 89km 不出建议，约 111km 出；纯本地照片不出建议")
    func candidateHomeDistance() {
        func clusterAt(_ lat: Double) -> [TripDetectionPhoto] {
            [
                photo("d1", day(2026, 7, 10, hour: 9), lat: lat, lon: homeLon),
                photo("d2", day(2026, 7, 10, hour: 18), lat: lat, lon: homeLon),
                photo("d3", day(2026, 7, 11, hour: 10), lat: lat, lon: homeLon),
                photo("d4", day(2026, 7, 11, hour: 19), lat: lat, lon: homeLon),
                photo("d5", day(2026, 7, 12, hour: 12), lat: lat, lon: homeLon),
            ]
        }
        // 常驻地以北 0.8° ≈ 89km（< 100km）：不出
        #expect(suggest(homePhotos() + clusterAt(homeLat + 0.8)).isEmpty)
        // 常驻地以北 1.0° ≈ 111km（≥ 100km）：出
        #expect(suggest(homePhotos() + clusterAt(homeLat + 1.0)).count == 1)
        // 纯常驻地照片（最密集簇即本地，距离 0）：不出
        #expect(suggest(homePhotos()).isEmpty)
    }

    // MARK: - ③ 重叠排除

    @Test("重叠排除：与现有旅行日期区间（含首尾两天）重叠不生成")
    func overlapExclusion() {
        let base = homePhotos() + awayPhotos()   // 异地簇 2026-07-10～07-12
        #expect(suggest(base).count == 1)

        func trip(_ s: Date, _ e: Date) -> Trip {
            Trip(name: "既有", startDate: Calendar.current.startOfDay(for: s),
                 endDate: Calendar.current.startOfDay(for: e))
        }
        // 区间相交（7/11～7/13）
        #expect(suggest(base, trips: [trip(day(2026, 7, 11), day(2026, 7, 13))]).isEmpty)
        // 尾日恰好是簇首日（旅行含首尾两天 ⇒ 重叠）
        #expect(suggest(base, trips: [trip(day(2026, 7, 8), day(2026, 7, 10))]).isEmpty)
        // 不相交（7/13～7/15）：仍生成
        #expect(suggest(base, trips: [trip(day(2026, 7, 13), day(2026, 7, 15))]).count == 1)
    }

    // MARK: - ④ 建议内容

    @Test("建议内容：最高频地点名、起止日历日、指纹稳定且随首张照片变化")
    func suggestionContentAndFingerprint() {
        let first = suggest(homePhotos() + awayPhotos())
        #expect(first.count == 1)
        let s = try! #require(first.first)
        #expect(s.suggestedName == "昆明")          // 昆明 3 票 > 大理 2 票
        #expect(s.startDate == Calendar.current.startOfDay(for: day(2026, 7, 10)))
        #expect(s.endDate == Calendar.current.startOfDay(for: day(2026, 7, 12)))
        #expect(s.photoCount == 5)
        #expect(s.photoIDs == ["a1", "a2", "a3", "a4", "a5"])

        // 同组输入指纹恒定；首张照片不同则指纹不同
        #expect(suggest(homePhotos() + awayPhotos()).first?.fingerprint == s.fingerprint)
        var renamed = awayPhotos()
        renamed[0] = photo("a0", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon, place: "昆明")
        #expect(suggest(homePhotos() + renamed).first?.fingerprint != s.fingerprint)
    }

    @Test("建议名：并列取时间最早者；空白名忽略；全无名留空")
    func suggestedNameRules() {
        let tie = [
            photo("t1", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon, place: "大理"),
            photo("t2", day(2026, 7, 10, hour: 18), lat: awayLat, lon: awayLon, place: "昆明"),
            photo("t3", day(2026, 7, 11, hour: 10), lat: awayLat, lon: awayLon, place: "大理"),
            photo("t4", day(2026, 7, 11, hour: 19), lat: awayLat, lon: awayLon, place: "昆明"),
            photo("t5", day(2026, 7, 12, hour: 12), lat: awayLat, lon: awayLon, place: "   "),
        ]
        #expect(suggest(homePhotos() + tie).first?.suggestedName == "大理")

        let noName = awayPhotos().map {
            photo($0.id, $0.createdAt, lat: $0.latitude, lon: $0.longitude)
        }
        #expect(suggest(homePhotos() + noName).first?.suggestedName == nil)
    }

    // MARK: - ⑤ 不参与检测

    @Test("无 GPS 照片：不参与聚类、不计入张数；全无定位时不出建议不崩溃")
    func noGPSIgnored() {
        let noFix = awayPhotos().map {
            photo($0.id, $0.createdAt, place: $0.locationName)   // 有地点名但无坐标
        }
        #expect(suggest(homePhotos() + noFix).isEmpty)

        // 4 张有坐标 + 1 张无坐标（同时段同地点语义）= 合格张数不足
        var mixed = awayPhotos()
        mixed[2] = photo("a3", day(2026, 7, 11, hour: 10), place: "昆明")
        #expect(suggest(homePhotos() + mixed).isEmpty)

        // 全无定位（常驻地也无法确定）：空结果不崩
        #expect(suggest(noFix).isEmpty)
        #expect(suggest([]).isEmpty)
    }

    @Test("手动移出（空串）与已指派照片不参与检测；移出照片仍计入常驻地")
    func manualTripIDIgnored() {
        var excluded = awayPhotos()
        excluded[0] = photo("a1", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon,
                            place: "昆明", tripID: TripStore.excludedTripID)
        #expect(suggest(homePhotos() + excluded).isEmpty)

        var assigned = awayPhotos()
        assigned[0] = photo("a1", day(2026, 7, 10, hour: 9), lat: awayLat, lon: awayLon,
                            place: "昆明", tripID: "some-trip-id")
        #expect(suggest(homePhotos() + assigned).isEmpty)

        // 常驻地照片被手动移出（trip_id 空串）仍应参与常驻地统计，异地簇照常出建议
        #expect(suggest(homePhotos(tripID: TripStore.excludedTripID) + awayPhotos()).count == 1)
    }

    // MARK: - ⑥ 持久层

    private func makeStores() throws -> (root: URL, photos: PhotoStore, trips: TripStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-trip-suggestion", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let photos = try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true))
        let trips = try TripStore(photoStore: photos)
        return (root, photos, trips)
    }

    /// 存一张带位置的照片并把拍摄时间改到指定日期。
    @discardableResult
    private func savePhoto(_ store: PhotoStore, index: Int, at date: Date,
                           lat: Double? = nil, lon: Double? = nil, place: String? = nil) throws -> PhotoRecord {
        let fix = lat.flatMap { la in lon.map { lo in
            LocationFix(latitude: la, longitude: lo, altitude: nil, timestamp: date)
        } }
        let record = try store.savePhoto(data: TestImageFactory.makeHEIF(index: index), location: fix)
        try store.dbPool.write { db in
            try db.execute(sql: "UPDATE photos SET createdAt = ? WHERE id = ?",
                           arguments: [date, record.id])
        }
        if let place { try store.updateLocationName(photoID: record.id, name: place) }
        var changed = record
        changed.createdAt = date
        return changed
    }

    /// 库内夹具：常驻地 6 张 + 异地 5 张，返回异地照片 id（按时间升序）。
    private func seedFixture(_ photos: PhotoStore) throws -> [String] {
        for (i, h) in homePhotos().enumerated() {
            try savePhoto(photos, index: i + 1, at: h.createdAt, lat: h.latitude, lon: h.longitude, place: h.locationName)
        }
        return try awayPhotos().enumerated().map {
            try savePhoto(photos, index: $0 + 11, at: $1.createdAt, lat: $1.latitude, lon: $1.longitude,
                          place: $1.locationName).id
        }
    }

    @Test("持久层：拒绝后不再重提（指纹落库）、重复拒绝幂等")
    func rejectPersistence() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try seedFixture(photos)

        let found = try trips.tripSuggestions(now: now)
        #expect(found.count == 1)
        let s = try #require(found.first)

        try trips.reject(suggestion: s)
        #expect(try trips.tripSuggestions(now: now).isEmpty)   // 同簇不再重提
        try trips.reject(suggestion: s)                        // 重复拒绝幂等

        let rows = try photos.dbPool.read { db in try TripSuggestionRejection.fetchAll(db) }
        #expect(rows.map(\.fingerprint) == [s.fingerprint])
    }

    @Test("持久层：接受建旅行——自动归入生效，随后同区间不再出建议")
    func acceptFlow() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        let awayIDs = try seedFixture(photos)

        let s = try #require(try trips.tripSuggestions(now: now).first)
        let trip = try trips.accept(suggestion: s)
        #expect(trip.name == "昆明")
        #expect(trip.startDate == Calendar.current.startOfDay(for: day(2026, 7, 10)))
        #expect(trip.endDate == Calendar.current.startOfDay(for: day(2026, 7, 12)))

        // 日期自动归入天然生效：异地 5 张全进旅行，常驻地 6 张不进
        #expect(try trips.photos(in: trip).map(\.id) == awayIDs)

        // 新区间与簇重叠：不再出建议
        #expect(try trips.tripSuggestions(now: now).isEmpty)
    }

    @Test("持久层：空库与全无定位库不崩，回空建议")
    func emptyDatabase() throws {
        let (root, photos, trips) = try makeStores()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try trips.tripSuggestions(now: now).isEmpty)

        _ = try savePhoto(photos, index: 1, at: day(2026, 7, 10))
        _ = try savePhoto(photos, index: 2, at: day(2026, 7, 11))
        #expect(try trips.tripSuggestions(now: now).isEmpty)
    }
}
