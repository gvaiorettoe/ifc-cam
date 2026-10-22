//
//  TripCenter.swift
//  IFC Cam
//
//  旅行会话层（旅行小册 UI 入口与分享任务）：持有 TripStore（真实旅行数据，
//  挂在普通模式照片库同一 sqlite），向视图暴露旅行列表与成员照片。
//  智能检测建议的 UI 呈现是另一接真项，不在本层。
//

import Foundation

@MainActor
@Observable
final class TripCenter {

    private let library: NormalPhotoLibrary
    private let tripStore: TripStore?

    private(set) var trips: [Trip] = []

    init(library: NormalPhotoLibrary) {
        self.library = library
        self.tripStore = library.store.flatMap { try? TripStore(photoStore: $0) }
        reload()
    }

    func reload() {
        trips = (try? tripStore?.trips()) ?? []
    }

    /// 旅行成员（手动指派优先 + 日期自动归入 + 手动移出排除，口径在 TripStore）。
    func photos(in trip: Trip) -> [PhotoRecord] {
        (try? tripStore?.photos(in: trip)) ?? []
    }

    func photoCount(in trip: Trip) -> Int {
        photos(in: trip).count
    }

    /// 手动创建（决策 #6：手动创建为主）。
    @discardableResult
    func createTrip(name: String, startDate: Date, endDate: Date) throws -> Trip {
        guard let tripStore else { throw TripStoreError.tripNotFound }
        let trip = try tripStore.createTrip(name: name, startDate: startDate, endDate: endDate)
        reload()
        return trip
    }

    /// 小册生成的真实照片库（渲染按 id 取图用）。
    var photoStore: PhotoStore? { library.store }
}
