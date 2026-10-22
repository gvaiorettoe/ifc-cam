//
//  TripBookletBuilder.swift
//  IFC Cam
//
//  旅行小册生成胶水（旅行小册 UI 入口与分享任务）：
//  真实 TripStore 成员照片 → TripBookletLayout 分页模型 → TripBookletRenderer 多页 PDF。
//  UI-free：文案（卷名/日期区间/日标/页脚）由调用方备好（五语言在视图层）。
//  照片经 CGImageSource 降采样读取（≤720px），原图永不改；
//  PDF 为像素绘制产物，天然不含 EXIF/GPS 元数据（W6 剥离口径）。
//

import Foundation
import UIKit

enum TripBookletFlowError: Error, Equatable {
    /// 空旅行/成员全失：不给生成（界面给明确文案）。
    case noPhotos
}

nonisolated enum TripBookletBuilder {

    /// 小册取图口径：长边 720px 降采样（PDF 叙事页足够；原图不读全分辨率）。
    static let maxPixelSize = 720

    /// 生成多页 PDF 到临时目录，返回文件 URL。
    /// - Parameters:
    ///   - photos: 旅行成员（调用方已按 TripStore 口径取出）
    ///   - tripName/dateRange/dateLabel/footer: 本地化文案由视图层备好
    static func makePDF(
        photos: [PhotoRecord],
        photoStore: PhotoStore,
        tripName: String,
        dateRange: String,
        dateLabel: (Date) -> String,
        footer: (Int, Int) -> String
    ) throws -> URL {
        guard !photos.isEmpty else { throw TripBookletFlowError.noPhotos }
        let groups = TripBookletLayout.dayGroups(for: photos, dateLabel: dateLabel)
        let pages = TripBookletLayout.pages(
            tripName: tripName, dateRange: dateRange, dayGroups: groups)
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("trip-booklet-\(UUID().uuidString).pdf")
        try TripBookletRenderer.render(
            pages: pages,
            footer: footer,
            loadImage: { loadImage(photoStore: photoStore, id: $0) },
            to: output
        )
        return output
    }

    /// 按 id 降采样取图（坏图/丢失 → nil，渲染层留空位不崩）。
    static func loadImage(photoStore: PhotoStore, id: String) -> UIImage? {
        guard let record = try? photoStore.photo(id: id),
              let data = try? photoStore.loadData(record) else { return nil }
        return DownsampledImage.uiImage(data: data, maxPixelSize: maxPixelSize)
    }
}
