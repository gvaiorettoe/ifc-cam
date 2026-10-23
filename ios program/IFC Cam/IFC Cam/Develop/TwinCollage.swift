//
//  TwinCollage.swift
//  IFC Cam
//
//  半格拼图成片（§3.1 存储方式·拼图）：按同格页预览的样子合成一张 HEIF——
//  深色片基（15120E）+ 米色齿孔带（14:8:22 比例同 SprocketBand）+ 两张等宽格
//  照片（fit 不裁切、黑底），横拍上下叠、竖拍左右并。两张原片保持不动；
//  拼图作为独立照片入库（filmSimID = nil——滤镜已烘焙在输入内，避免二次调色）。
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 拼图布局（纯数据可单测）：坐标均以画布左下角为原点（CGContext 约定）。
struct TwinCollageLayout: Equatable {
    let canvas: CGSize
    let photoA: CGRect
    let photoB: CGRect
    let holes: [CGRect]
}

enum TwinCollage {

    struct Output: Sendable, Equatable {
        let data: Data
        let width: Int32
        let height: Int32
    }

    enum CollageError: Error {
        case decodeFailed
        case contextFailed
        case encodeFailed
    }

    /// 输出长边上限（超过则整张画布等比缩小，保持预览比例）。
    static let maxLongEdge: CGFloat = 2400
    /// 齿孔带厚度占照片格宽的比例（预览：14pt 带 / ~170pt 格）。
    static let bandRatio: CGFloat = 0.08

    /// 合成拼图。photoA/photoB 为已按胶片模拟渲染好的 HEIF 字节（与预览同源）；
    /// landscape = 同格页排版方向（沿用第一张的判定，与预览一致）。
    nonisolated static func render(photoA: Data, photoB: Data, landscape: Bool) throws -> Output {
        guard let imageA = Self.decode(photoA), let imageB = Self.decode(photoB) else {
            throw CollageError.decodeFailed
        }
        let layout = Self.layout(imageA: imageA, imageB: imageB, landscape: landscape)
        let width = Int(layout.canvas.width)
        let height = Int(layout.canvas.height)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CollageError.contextFailed }
        Self.draw(context: context, imageA: imageA, imageB: imageB, layout: layout)
        guard let cgImage = context.makeImage() else { throw CollageError.contextFailed }

        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            out as CFMutableData, UTType.heic.identifier as CFString, 1, nil)
        else { throw CollageError.encodeFailed }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw CollageError.encodeFailed }
        return Output(
            data: out as Data,
            width: Int32(cgImage.width),
            height: Int32(cgImage.height)
        )
    }

    // MARK: - 布局（纯函数）

    /// 预览语义：照片格等宽、fit 不裁切（任一方向留黑边）；横拍（上下叠）逐行
    /// 各自高度，竖拍（左右并）两格同高、逐张上下居中；齿孔带按预览比例缩放。
    /// 画布超出 maxLongEdge 时整张等比缩小（照片不放大，只会缩小）。
    nonisolated static func layout(imageA: CGImage, imageB: CGImage, landscape: Bool) -> TwinCollageLayout {
        let cellW = min(CGFloat(imageA.width), CGFloat(imageB.width))
        func fitHeight(_ image: CGImage) -> CGFloat {
            cellW * CGFloat(image.height) / CGFloat(image.width)
        }
        let band = max(10, (cellW * bandRatio).rounded())
        let start = (band * 7 / 14).rounded()
        let hole = max(4, (band * 8 / 14).rounded())
        let period = (band * 22 / 14).rounded()
        let margin = max(2, (band * 4 / 14).rounded())

        let canvas: CGSize
        let rectA: CGRect
        let rectB: CGRect
        if landscape {
            // 上下叠：A 上 B 下（CG 坐标 y 向上，故 A 的 y 更大）
            let hA = fitHeight(imageA)
            let hB = fitHeight(imageB)
            canvas = CGSize(width: cellW + 2 * band, height: hA + hB + 2 * band)
            rectA = CGRect(x: band, y: band + hB, width: cellW, height: hA)
            rectB = CGRect(x: band, y: band, width: cellW, height: hB)
        } else {
            // 左右并：A 左 B 右，同高居中
            let hA = fitHeight(imageA)
            let hB = fitHeight(imageB)
            let rowH = max(hA, hB)
            canvas = CGSize(width: 2 * cellW + 2 * band, height: rowH + 2 * band)
            rectA = CGRect(x: band, y: band + (rowH - hA) / 2, width: cellW, height: hA)
            rectB = CGRect(x: band + cellW, y: band + (rowH - hB) / 2, width: cellW, height: hB)
        }

        // 齿孔：横带沿 x 排（上下边），竖带沿 y 排（左右边）；首尾留白同 SprocketBand
        var holes: [CGRect] = []
        func makeBand(origin: CGPoint, alongLength: CGFloat, horizontal: Bool) {
            var p = start
            while p + hole <= alongLength - margin {
                let rect = horizontal
                    ? CGRect(x: p, y: origin.y + (band - hole) / 2, width: hole, height: hole)
                    : CGRect(x: origin.x + (band - hole) / 2, y: p, width: hole, height: hole)
                holes.append(rect)
                p += period
            }
        }
        if landscape {
            makeBand(origin: .zero, alongLength: canvas.width, horizontal: true)
            makeBand(origin: CGPoint(x: 0, y: canvas.height - band), alongLength: canvas.width, horizontal: true)
        } else {
            makeBand(origin: .zero, alongLength: canvas.height, horizontal: false)
            makeBand(origin: CGPoint(x: canvas.width - band, y: 0), alongLength: canvas.height, horizontal: false)
        }

        // 输出长边封顶：整张等比缩小
        let scale = min(1, maxLongEdge / max(canvas.width, canvas.height))
        func scaled(_ rect: CGRect) -> CGRect {
            CGRect(x: (rect.origin.x * scale).rounded(),
                   y: (rect.origin.y * scale).rounded(),
                   width: (rect.size.width * scale).rounded(),
                   height: (rect.size.height * scale).rounded())
        }
        let holeSize = (hole * scale).rounded()
        return TwinCollageLayout(
            canvas: CGSize(width: (canvas.width * scale).rounded(),
                           height: (canvas.height * scale).rounded()),
            photoA: scaled(rectA),
            photoB: scaled(rectB),
            holes: holes.map { holeRect in
                CGRect(x: (holeRect.origin.x * scale).rounded(),
                       y: (holeRect.origin.y * scale).rounded(),
                       width: holeSize,
                       height: holeSize)
            }
        )
    }

    // MARK: - 绘制

    private static func draw(
        context: CGContext, imageA: CGImage, imageB: CGImage, layout: TwinCollageLayout
    ) {
        // 片基（同 SprocketBand 背景）
        context.setFillColor(color(hex: 0x15120E, alpha: 1))
        context.fill(CGRect(origin: .zero, size: layout.canvas))
        // 齿孔（米色、0.88 透明度、1.5/8 圆角，同 SprocketBand）
        context.setFillColor(color(hex: 0xF8F4E9, alpha: 0.88))
        for holeRect in layout.holes {
            let radius = holeRect.width * 1.5 / 8
            context.addPath(CGPath(
                roundedRect: holeRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        // 照片：黑底 fit（同 photoCell 的 .background(.black)）
        context.setFillColor(color(hex: 0x000000, alpha: 1))
        context.fill(layout.photoA)
        context.fill(layout.photoB)
        context.draw(imageA, in: layout.photoA)
        context.draw(imageB, in: layout.photoB)
    }

    /// 已渲染 HEIF 字节 → CGImage（拼图输入均为无 EXIF 方向的正向图，不需转正）。
    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func color(hex: UInt32, alpha: CGFloat) -> CGColor {
        CGColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
