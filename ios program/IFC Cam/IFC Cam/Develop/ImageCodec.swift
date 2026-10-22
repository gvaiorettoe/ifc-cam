//
//  ImageCodec.swift
//  IFC Cam
//
//  计划 F4：冲扫管线的编解码桥——HEIF Data ↔ FloatImage（RGB 交错 Float32，0...1）。
//  解码/编码均走 sRGB 8bit 上下文（noneSkipLast），不做颜色管理漂移；
//  量化语义与 FloatImage.quantizedRGB8() 一致（clip [0,1] → ×255 → 截断）。
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageCodecError: Error, Equatable {
    case decodeFailed
    case contextCreationFailed
    case encodeFailed
    case destinationFailed
}

nonisolated enum ImageCodec {

    /// HEIF/PNG/JPEG Data → FloatImage（RGB 交错，逐字节 /255，与基准测试解码路径同构）。
    /// 应用原始 EXIF 方向（格式矩阵：转正后进入预览/调色/成片；原图字节不动——
    /// CreateImageAtIndex 不做方向变换，在此按源属性显式应用；W10 竖横混拍验收）。
    static func decode(_ data: Data) throws -> FloatImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImageCodecError.decodeFailed }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let orientationRaw = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value,
              let orientation = CGImagePropertyOrientation(rawValue: orientationRaw),
              orientation != .up
        else { return try decode(image) }
        return try decode(image, applying: orientation)
    }

    /// 仅供相册显示的可重建缩略图；ImageIO 在解码时应用原始 EXIF 方向。
    static func decodeThumbnail(_ data: Data, maxPixelSize: Int) throws -> FloatImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary) else { throw ImageCodecError.decodeFailed }
        return try decode(image)
    }

    /// CGImage → FloatImage（试片缩略图等内存位图入口；与 decode 同一逐字节语义）。
    static func floatImage(from image: CGImage) throws -> FloatImage {
        try decode(image)
    }

    private static func decode(_ image: CGImage) throws -> FloatImage {
        let width = image.width
        let height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageCodecError.contextCreationFailed }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for p in 0..<(width * height) {
            rgb[p * 3] = rgba[p * 4]
            rgb[p * 3 + 1] = rgba[p * 4 + 1]
            rgb[p * 3 + 2] = rgba[p * 4 + 2]
        }
        return FloatImage(width: width, height: height, rgb8: rgb)
    }

    /// 带 EXIF 方向的全分辨率解码：按方向把源图变换绘制进转正后的位图。
    /// 注意：裸位图 CGContext 的绘制/逐字节读回语义下，「UIKit 经典方向表」的左右旋会互换——
    /// 下表已按本上下文语义逐方向用 ImageIO 官方转正（decodeThumbnail）全 8 方向对照验证
    /// （见 FormatMatrixMediaTests）。注释给出输出位图坐标 (x,y) 取自源图的哪个像素。
    private static func decode(_ image: CGImage, applying orientation: CGImagePropertyOrientation) throws -> FloatImage {
        let width = image.width
        let height = image.height
        let swapWH: Bool = orientation == .left || orientation == .leftMirrored
            || orientation == .right || orientation == .rightMirrored
        let outWidth = swapWH ? height : width
        let outHeight = swapWH ? width : height
        var rgba = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba, width: outWidth, height: outHeight,
                bitsPerComponent: 8, bytesPerRow: outWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageCodecError.contextCreationFailed }
        let size = CGSize(width: width, height: height)
        // W=源宽, H=源高；6/8 系交换宽高（见上方 swapWH）。
        let W = size.width, H = size.height
        let transform: CGAffineTransform
        switch orientation {
        case .up:            // out(x,y) = src(x, y)
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)
        case .upMirrored:    // out(x,y) = src(W−1−x, y)
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)
        case .down:          // out(x,y) = src(W−1−x, H−1−y)
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)
        case .downMirrored:  // out(x,y) = src(x, H−1−y)
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
        case .leftMirrored:  // out(x,y) = src(y, x)（主对角线转置）
            transform = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: H, ty: W)
        case .right:         // out(x,y) = src(y, H−1−x)（顺时针 90° 转正）
            transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: W)
        case .rightMirrored: // out(x,y) = src(W−1−y, H−1−x)（反对角线转置）
            transform = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .left:          // out(x,y) = src(W−1−y, x)（逆时针 90° 转正）
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: H, ty: 0)
        @unknown default:
            transform = .identity
        }
        context.concatenate(transform)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        var rgb = [UInt8](repeating: 0, count: outWidth * outHeight * 3)
        for p in 0..<(outWidth * outHeight) {
            rgb[p * 3] = rgba[p * 4]
            rgb[p * 3 + 1] = rgba[p * 4 + 1]
            rgb[p * 3 + 2] = rgba[p * 4 + 2]
        }
        return FloatImage(width: outWidth, height: outHeight, rgb8: rgb)
    }

    /// FloatImage → HEIF Data（clip → ×255 截断量化，与 Web 成片落盘语义一致）。
    static func encodeHEIF(_ image: FloatImage) throws -> Data {
        let cgImage = try makeCGImage(image)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.heic.identifier as CFString, 1, nil)
        else { throw ImageCodecError.destinationFailed }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageCodecError.encodeFailed }
        return data as Data
    }

    /// FloatImage → CGImage（试片缩略图回显用；量化语义与 encodeHEIF 相同）。
    static func cgImage(from image: FloatImage) throws -> CGImage {
        try makeCGImage(image)
    }

    private static func makeCGImage(_ image: FloatImage) throws -> CGImage {
        let width = image.width
        let height = image.height
        let rgb = image.quantizedRGB8()
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for p in 0..<(width * height) {
            rgba[p * 4] = rgb[p * 3]
            rgba[p * 4 + 1] = rgb[p * 3 + 1]
            rgba[p * 4 + 2] = rgb[p * 3 + 2]
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let cgImage = context.makeImage()
        else { throw ImageCodecError.contextCreationFailed }
        return cgImage
    }
}
