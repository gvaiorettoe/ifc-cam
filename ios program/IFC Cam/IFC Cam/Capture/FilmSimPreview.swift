//
//  FilmSimPreview.swift
//  IFC Cam
//
//  普通模式胶片模拟试片（对齐 Web normal.js openFilmSheet）：
//  抓当前取景帧缩小作底图，逐卷走 CPU 参考管线（与成片同一纪律）渲染缩略图。
//  纯函数装配，可单测；视图层只负责展示与选择。
//

import CoreImage
import CoreVideo
import UIKit

nonisolated enum FilmSimPreview {

    /// 试片底图最长边（Web 抓帧 0.25 缩放；此处钉在小尺寸，逐卷渲染足够快）。
    static let baseMaxPixelSize = 512

    /// 从相机视频帧取试片底图：转正（后置竖拍 = 顺时针 90°）并缩放到限定尺寸内。
    static func baseImage(from pixelBuffer: CVPixelBuffer,
                          maxPixelSize: Int = baseMaxPixelSize) -> FloatImage? {
        let oriented = CIImage(cvPixelBuffer: pixelBuffer).oriented(.right)
        let extent = oriented.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, CGFloat(maxPixelSize) / max(extent.width, extent.height))
        let scaled = oriented.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return try? ImageCodec.floatImage(from: cgImage)
    }

    /// 逐卷渲染试片缩略图；单卷失败跳过（缺资源等），不让整排空白。
    static func render(base: FloatImage, stocks: [FilmStock]) async -> [String: UIImage] {
        var result: [String: UIImage] = [:]
        for stock in stocks {
            if Task.isCancelled { break }
            guard let configuration = try? FilmPreviewConfiguration.load(for: stock),
                  let cgImage = try? ImageCodec.cgImage(
                    from: Pipeline.process(base, configuration: configuration).image)
            else { continue }
            result[stock.id] = UIImage(cgImage: cgImage)
        }
        return result
    }
}
