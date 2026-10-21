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
    static func decode(_ data: Data) throws -> FloatImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImageCodecError.decodeFailed }
        return try decode(image)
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

    /// FloatImage → HEIF Data（clip → ×255 截断量化，与 Web 成片落盘语义一致）。
    static func encodeHEIF(_ image: FloatImage) throws -> Data {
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
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.heic.identifier as CFString, 1, nil)
        else { throw ImageCodecError.destinationFailed }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageCodecError.encodeFailed }
        return data as Data
    }
}
