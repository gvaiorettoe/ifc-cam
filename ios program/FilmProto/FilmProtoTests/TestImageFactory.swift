//
//  TestImageFactory.swift
//  FilmProtoTests
//
//  合成 HEIF 生成器：为原子保存测试提供确定、唯一的图像数据。
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum TestImageFactory {

    static let width = 1920
    static let height = 1440

    /// 基准像素（确定性图案），所有测试图在此基础上写入 index 标记。
    private static let basePixels: [UInt8] = {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            px[i * 4 + 0] = UInt8(truncatingIfNeeded: i)
            px[i * 4 + 1] = UInt8(truncatingIfNeeded: i >> 8)
            px[i * 4 + 2] = UInt8(truncatingIfNeeded: i >> 16)
            px[i * 4 + 3] = 255
        }
        return px
    }()

    /// 生成第 index 张合成 HEIF：在基准像素上写入 index 标记，保证每张唯一。
    static func makeHEIF(index: Int) throws -> Data {
        var px = basePixels
        px.withUnsafeMutableBytes { buf in
            buf.storeBytes(of: UInt32(truncatingIfNeeded: index), toByteOffset: 0, as: UInt32.self)
        }
        let mid = (width * height / 2) * 4
        px[mid] = UInt8(truncatingIfNeeded: index)
        px[mid + 1] = UInt8(truncatingIfNeeded: index >> 4)

        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              )
        else { throw FactoryError.pixelBuffer }

        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil)
        else { throw FactoryError.destination }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.encode }
        return out as Data
    }

    /// 判断图像数据是否完整可解码（用于「无半截文件」断言）。
    static func isCompleteImageFile(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetStatus(source) == .statusComplete
    }

    enum FactoryError: Error {
        case pixelBuffer
        case destination
        case encode
    }
}
