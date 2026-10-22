//
//  FootprintLibrary.swift
//  IFC Cam
//
//  地图足迹（决策 #22）：照片钉在拍摄位置；地点名经 CLGeocoder 反解析并
//  持久化缓存到照片记录（locationName），不频繁反解析。
//  足迹只取普通模式照片库——拍摄中的胶卷在所有入口不可见（决策 #30）。
//  按旅行过滤待旅行小册专项落地（旅行实体当前仅 Mock）。
//
//  反解析经 Geocoding 抽象，测试用假解析器并断言缓存只调一次。
//

import CoreLocation
import Foundation

/// 一枚足迹钉。
struct FootprintPoint: Identifiable, Equatable, Sendable {
    let id: String              // photoID
    let latitude: Double
    let longitude: Double
    let takenAt: Date
    var placeName: String?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// 地点反解析抽象：生产 = CLGeocoder；测试 = 假解析器。
protocol Geocoding: Sendable {
    /// 反解析地点名；失败返回 nil（不阻断足迹展示）。
    func reverseGeocode(latitude: Double, longitude: Double) async -> String?
}

struct CLGeocoderReverse: Geocoding {
    func reverseGeocode(latitude: Double, longitude: Double) async -> String? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: latitude, longitude: longitude)
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first
        else { return nil }
        // 优先兴趣点/地名，其次 locality（城市）；与系统地图标注口径一致
        return placemark.name ?? placemark.locality
    }
}

@MainActor
@Observable
final class FootprintLibrary {
    private(set) var points: [FootprintPoint] = []

    private let photoStore: PhotoStore?
    private let geocoder: any Geocoding

    init(photoStore: PhotoStore?, geocoder: any Geocoding) {
        self.photoStore = photoStore
        self.geocoder = geocoder
    }

    /// 重载足迹：先出库内缓存名，再对缺名的点逐个反解析并写回缓存。
    func reload() async {
        guard let photoStore,
              let records = try? photoStore.photosWithLocation() else {
            points = []
            return
        }
        var resolved: [FootprintPoint] = []
        for record in records {
            guard let latitude = record.latitude, let longitude = record.longitude else { continue }
            var name = record.locationName
            if name == nil,
               let geocoded = await geocoder.reverseGeocode(latitude: latitude, longitude: longitude),
               !geocoded.isEmpty {
                name = geocoded
                try? photoStore.updateLocationName(photoID: record.id, name: geocoded)
            }
            resolved.append(FootprintPoint(
                id: record.id,
                latitude: latitude,
                longitude: longitude,
                takenAt: record.createdAt,
                placeName: name
            ))
        }
        points = resolved
    }
}
