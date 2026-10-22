//
//  TripStore.swift
//  IFC Cam
//
//  旅拍（决策 #6：手动创建为主）与旅行小册数据层（待办 D8）：
//  - 旅行 = 名称 + 起止日期；期间照片自动归入（按拍摄时间）；
//  - 事后补录/移出：手动指派 trip_id 优先于日期自动归入；
//    trip_id 置空串 = 手动移出（不再落入任何自动归入）；
//  - trips 表与 photos.trip_id 由本 store 的迁移负责（v6），
//    与 PhotoStore 的 F1 纪律互不干扰。
//
//  智能检测建议（决策 #6，2026-10-21 实施）：纯逻辑在 TripSuggestionEngine；
//  本层负责读检测输入（含 trip_id 列）、剔除已拒绝指纹、接受建旅行与拒绝持久化（v7）。
//

import Foundation
import GRDB

/// 一次旅行。
struct Trip: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable, Identifiable {
    var id: String
    var name: String
    /// 起止日期（含首尾两天，按日历日比较）。
    var startDate: Date
    var endDate: Date
    var createdAt: Date

    static let databaseTableName = "trips"

    enum CodingKeys: String, CodingKey {
        case id, name
        case startDate = "start_date"
        case endDate = "end_date"
        case createdAt = "created_at"
    }

    init(id: String = UUID().uuidString, name: String, startDate: Date, endDate: Date) {
        self.id = id
        self.name = name
        self.startDate = startDate
        self.endDate = endDate
        self.createdAt = .now
    }
}

enum TripStoreError: Error, Equatable {
    case tripNotFound
    case invalidDateRange
}

/// 已拒绝的建议簇指纹（决策 #6：同一簇不再重提）。
struct TripSuggestionRejection: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    var fingerprint: String
    var rejectedAt: Date

    static let databaseTableName = "trip_suggestion_rejections"

    enum CodingKeys: String, CodingKey {
        case fingerprint
        case rejectedAt = "rejected_at"
    }
}

/// photos 行的检测投影（PhotoRecord 不含 trip_id 列，这里单独取）。
private struct TripDetectionRow: Decodable, FetchableRecord {
    var id: String
    var createdAt: Date
    var latitude: Double?
    var longitude: Double?
    var locationName: String?
    var tripID: String?

    enum CodingKeys: String, CodingKey {
        case id, createdAt, latitude, longitude
        case locationName = "location_name"
        case tripID = "trip_id"
    }
}

nonisolated final class TripStore: @unchecked Sendable {

    /// 手动移出标记：trip_id 置空串表示「手动移出，不参与任何自动归入」。
    static let excludedTripID = ""

    private let dbPool: DatabasePool
    private let calendar: Calendar

    init(photoStore: PhotoStore, calendar: Calendar = .current) throws {
        self.dbPool = photoStore.dbPool
        self.calendar = calendar
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v6_trips") { db in
            try db.create(table: "trips") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("start_date", .datetime).notNull()
                t.column("end_date", .datetime).notNull()
                t.column("created_at", .datetime).notNull()
            }
            try db.alter(table: "photos") { t in
                t.add(column: "trip_id", .text)
            }
        }
        // 决策 #6 智能检测建议：已拒绝簇指纹（同一簇不再重提）。
        migrator.registerMigration("v7_trip_suggestion_rejections") { db in
            try db.create(table: "trip_suggestion_rejections") { t in
                t.primaryKey("fingerprint", .text)
                t.column("rejected_at", .datetime).notNull()
            }
        }
        try migrator.migrate(dbPool)
    }

    // MARK: - CRUD

    @discardableResult
    func createTrip(name: String, startDate: Date, endDate: Date) throws -> Trip {
        let start = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)
        guard end >= start else { throw TripStoreError.invalidDateRange }
        let trip = Trip(name: name, startDate: start, endDate: end)
        try dbPool.write { db in try trip.insert(db) }
        return trip
    }

    func trips() throws -> [Trip] {
        try dbPool.read { db in
            try Trip.order(Column("start_date").desc).fetchAll(db)
        }
    }

    func renameTrip(id: String, name: String, startDate: Date, endDate: Date) throws {
        let start = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)
        guard end >= start else { throw TripStoreError.invalidDateRange }
        try dbPool.write { db in
            guard var trip = try Trip.fetchOne(db, key: id) else {
                throw TripStoreError.tripNotFound
            }
            trip.name = name
            trip.startDate = start
            trip.endDate = end
            try trip.update(db)
        }
    }

    func deleteTrip(id: String) throws {
        try dbPool.write { db in
            // 手动指派随旅行删除回到自动归入（清掉 trip_id）
            try db.execute(
                sql: "UPDATE photos SET trip_id = NULL WHERE trip_id = ?",
                arguments: [id]
            )
            _ = try Trip.deleteOne(db, key: id)
        }
    }

    // MARK: - 成员（自动归入 + 手动补录/移出）

    /// 旅行内照片（拍摄时间升序）：
    /// 手动指派（trip_id = 本旅行）优先；未指派时按拍摄日落入起止日期自动归入；
    /// trip_id 为空串 = 手动移出，不参与。
    /// 拍摄时间口径（W6）：COALESCE(taken_at, createdAt)——导入件按 EXIF 原时间归入。
    func photos(in trip: Trip) throws -> [PhotoRecord] {
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: trip.endDate) else {
            throw TripStoreError.invalidDateRange
        }
        return try dbPool.read { db in
            try PhotoRecord.fetchAll(db, sql: """
                SELECT * FROM photos
                WHERE trip_id = ?
                   OR (trip_id IS NULL
                       AND COALESCE(taken_at, createdAt) >= ?
                       AND COALESCE(taken_at, createdAt) < ?)
                ORDER BY COALESCE(taken_at, createdAt)
                """, arguments: [trip.id, trip.startDate, dayEnd])
        }
    }

    /// 手动补录：把照片指派进旅行（不论拍摄日期）。
    func include(photoID: String, in trip: Trip) throws {
        try setTripID(photoID: photoID, tripID: trip.id)
    }

    /// 手动移出：照片不再属于任何旅行（自动归入也不再命中）。
    func exclude(photoID: String) throws {
        try setTripID(photoID: photoID, tripID: Self.excludedTripID)
    }

    /// 恢复自动归入（清除手动标记）。
    func resetToAuto(photoID: String) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE photos SET trip_id = NULL WHERE id = ?",
                arguments: [photoID]
            )
        }
    }

    private func setTripID(photoID: String, tripID: String) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "UPDATE photos SET trip_id = ? WHERE id = ?",
                arguments: [tripID, photoID]
            )
        }
    }

    // MARK: - 智能检测建议（决策 #6）

    /// 全部照片的检测输入（有 GPS / 未指派的筛选由引擎判定）。
    func detectionInputs() throws -> [TripDetectionPhoto] {
        try dbPool.read { db in
            try TripDetectionRow
                .fetchAll(db, sql: """
                    SELECT id, createdAt, latitude, longitude, location_name, trip_id FROM photos
                    """)
                .map {
                    TripDetectionPhoto(
                        id: $0.id, createdAt: $0.createdAt,
                        latitude: $0.latitude, longitude: $0.longitude,
                        locationName: $0.locationName, tripID: $0.tripID
                    )
                }
        }
    }

    /// 当前待展示的旅行建议：引擎检测结果剔除已拒绝指纹。
    func tripSuggestions(
        now: Date = .now,
        thresholds: TripSuggestionThresholds = .init()
    ) throws -> [TripSuggestion] {
        let inputs = try detectionInputs()
        let existing = try trips()
        let rejected = try dbPool.read { db in
            try String.fetchAll(db, sql: "SELECT fingerprint FROM trip_suggestion_rejections")
        }
        return TripSuggestionEngine
            .suggestions(photos: inputs, trips: existing, thresholds: thresholds, calendar: calendar, now: now)
            .filter { !rejected.contains($0.fingerprint) }
    }

    /// 接受建议：按建议起止日期建旅行；日期自动归入规则天然生效，无需逐张指派。
    @discardableResult
    func accept(suggestion: TripSuggestion, name: String? = nil) throws -> Trip {
        try createTrip(
            name: name ?? suggestion.suggestedName ?? "",
            startDate: suggestion.startDate,
            endDate: suggestion.endDate
        )
    }

    /// 拒绝建议：持久化簇指纹（重复拒绝幂等），同一簇不再重提。
    func reject(suggestion: TripSuggestion) throws {
        try dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO trip_suggestion_rejections (fingerprint, rejected_at) VALUES (?, ?)",
                arguments: [suggestion.fingerprint, Date()]
            )
        }
    }
}
