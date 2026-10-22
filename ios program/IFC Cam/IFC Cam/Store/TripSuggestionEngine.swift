//
//  TripSuggestionEngine.swift
//  IFC Cam
//
//  旅行智能检测建议（决策 #6，2026-10-21 用户批准实施）纯逻辑层：
//  - 只检测「有 GPS 且未指派旅行」的照片（trip_id 非空 = 已在旅行或手动移出，不参与）；
//  - 时空聚类：相邻照片时间差 ≤ maxGap 且与簇中心距离 ≤ clusterRadiusKm 归入同簇；
//  - 候选条件：跨 ≥ minSpanDays 个日历日、照片数 ≥ minPhotos、
//    簇中心距常驻地（近 homeWindow 内最密集簇的中心）≥ minDistanceFromHomeKm；
//  - 与现有旅行日期区间（含首尾两天）重叠的簇不生成建议；
//  - 建议名取簇内最高频非空 locationName（无则 nil，由用户填写）；
//  - 簇指纹 = SHA-256(首张照片 id | 起始日历日)，拒绝持久化以此为准，同簇不再重提。
//
//  本文件不碰数据库；检测输入读取与拒绝记录持久化在 TripStore（v7 迁移）。
//

import CryptoKit
import Foundation

/// 检测用照片输入（自 photos 行抽取；PhotoRecord 不含 trip_id 列，故单列本结构）。
struct TripDetectionPhoto: Equatable, Sendable {
    var id: String
    var createdAt: Date
    var latitude: Double?
    var longitude: Double?
    var locationName: String?
    /// nil = 未指派（参与检测）；非空（含空串 = 手动移出）不参与检测，但仍计入常驻地统计。
    var tripID: String?
}

/// 可注入的检测阈值（默认值为决策 #6 实施口径）。
struct TripSuggestionThresholds: Equatable, Sendable {
    /// 相邻照片时间差上限（同簇）。
    var maxGap: TimeInterval = 24 * 3600
    /// 与簇中心距离上限（同簇），公里。
    var clusterRadiusKm: Double = 100
    /// 候选下限：簇跨日历日数。
    var minSpanDays: Int = 2
    /// 候选下限：簇内照片数。
    var minPhotos: Int = 5
    /// 候选下限：簇中心距常驻地，公里。
    var minDistanceFromHomeKm: Double = 100
    /// 常驻地统计窗口（近 30 天）。
    var homeWindow: TimeInterval = 30 * 24 * 3600
}

/// 一条旅行建议。
struct TripSuggestion: Equatable, Sendable {
    /// 簇指纹；拒绝记录以此持久化。
    var fingerprint: String
    /// 建议旅行名（簇内最高频非空地点名；无则 nil，由用户填写）。
    var suggestedName: String?
    /// 起止日期（簇内首尾拍摄日，按日历日归一）。
    var startDate: Date
    var endDate: Date
    var photoCount: Int
    var photoIDs: [String]
}

enum TripSuggestionEngine {

    static func suggestions(
        photos: [TripDetectionPhoto],
        trips: [Trip],
        thresholds: TripSuggestionThresholds = .init(),
        calendar: Calendar = .current,
        now: Date = .now
    ) -> [TripSuggestion] {
        // 常驻地：近 homeWindow 内全部有 GPS 照片（不限指派状态）的最密集簇中心。
        // 无法确定常驻地时保守不产出建议——「异地」无从判定。
        let windowStart = now.addingTimeInterval(-thresholds.homeWindow)
        let windowLocated = photos.filter {
            $0.latitude != nil && $0.longitude != nil
                && $0.createdAt >= windowStart && $0.createdAt <= now
        }
        guard let home = homeCenter(windowLocated, thresholds: thresholds) else { return [] }

        // 参与检测：有 GPS 且 trip_id 为 nil（未指派）。
        let eligible = photos
            .filter { $0.latitude != nil && $0.longitude != nil && $0.tripID == nil }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }

        return cluster(eligible, thresholds: thresholds).compactMap { members in
            guard members.count >= thresholds.minPhotos,
                  let first = members.first, let last = members.last else { return nil }
            let startDay = calendar.startOfDay(for: first.createdAt)
            let endDay = calendar.startOfDay(for: last.createdAt)
            let spanDays = (calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1
            guard spanDays >= thresholds.minSpanDays else { return nil }
            guard distanceKm(centroid(of: members), home) >= thresholds.minDistanceFromHomeKm else { return nil }
            // 与现有旅行日期区间（含首尾两天）重叠即不生成
            guard !trips.contains(where: { startDay <= $0.endDate && endDay >= $0.startDate }) else { return nil }
            return TripSuggestion(
                fingerprint: fingerprint(firstPhotoID: first.id, startDay: startDay, calendar: calendar),
                suggestedName: mostFrequentName(in: members),
                startDate: startDay,
                endDate: endDay,
                photoCount: members.count,
                photoIDs: members.map(\.id)
            )
        }
    }

    // MARK: - 聚类与几何（internal 供测试直接验证边界）

    /// 时空聚类（输入须已按时间升序）：相邻时间差 ≤ maxGap 且与当前簇中心距离 ≤ clusterRadiusKm 归入同簇。
    static func cluster(
        _ photos: [TripDetectionPhoto],
        thresholds: TripSuggestionThresholds
    ) -> [[TripDetectionPhoto]] {
        var clusters: [[TripDetectionPhoto]] = []
        var current: [TripDetectionPhoto] = []
        for photo in photos where photo.latitude != nil && photo.longitude != nil {
            guard let previous = current.last else {
                current = [photo]
                continue
            }
            let gap = photo.createdAt.timeIntervalSince(previous.createdAt)
            let distance = distanceKm((photo.latitude!, photo.longitude!), centroid(of: current))
            if gap <= thresholds.maxGap && distance <= thresholds.clusterRadiusKm {
                current.append(photo)
            } else {
                clusters.append(current)
                current = [photo]
            }
        }
        if !current.isEmpty { clusters.append(current) }
        return clusters
    }

    /// 常驻地：最密集簇（照片数最多，并列取时间最早簇）的中心；无照片回 nil。
    static func homeCenter(
        _ photos: [TripDetectionPhoto],
        thresholds: TripSuggestionThresholds
    ) -> (lat: Double, lon: Double)? {
        let sorted = photos.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        guard let densest = cluster(sorted, thresholds: thresholds).max(by: { $0.count < $1.count }) else {
            return nil
        }
        return centroid(of: densest)
    }

    /// 球面距离（haversine，平均地球半径），公里。纬度 1° ≈ 111.195km。
    static func distanceKm(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
        let radius = 6371.0088
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(sqrt(h))
    }

    /// 簇中心 = 成员经纬度均值（调用方保证成员均有 GPS）。
    static func centroid(of photos: [TripDetectionPhoto]) -> (lat: Double, lon: Double) {
        var lat = 0.0, lon = 0.0
        for photo in photos { lat += photo.latitude ?? 0; lon += photo.longitude ?? 0 }
        return (lat / Double(photos.count), lon / Double(photos.count))
    }

    /// 簇内最高频非空地点名；并列取时间最早出现者；全无名回 nil。
    private static func mostFrequentName(in members: [TripDetectionPhoto]) -> String? {
        var counts: [String: Int] = [:]
        var firstSeen: [String] = []
        for member in members {
            guard let raw = member.locationName else { continue }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if counts[name] == nil { firstSeen.append(name) }
            counts[name, default: 0] += 1
        }
        return firstSeen.max { counts[$0, default: 0] < counts[$1, default: 0] }
    }

    /// 簇指纹：SHA-256(首张照片 id | 起始日历日)。同组输入恒定，便于拒绝后识别同簇。
    private static func fingerprint(firstPhotoID: String, startDay: Date, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: startDay)
        let raw = "\(firstPhotoID)|\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
