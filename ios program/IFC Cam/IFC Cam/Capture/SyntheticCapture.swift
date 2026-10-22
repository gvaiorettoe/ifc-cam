//
//  SyntheticCapture.swift
//  IFC Cam
//
//  确定性合成原片生成器：渐变底 + 对角标记 + index 色偏，编码为 HEIF。
//  用途严格限定为：① 模拟器/无相机硬件的 DEBUG 拍摄回退（调用点 #if DEBUG 门控，
//  真机永远走 CameraController 真实采集）；② #Preview 与 UI 测试夹具种子。
//  尺寸取小（480×640 竖幅），保证「拍 → 封卷 → 冲扫 → 拉卷」环路在模拟器上快速可演。
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SyntheticCapture {

    static let width = 480
    static let height = 640

    enum FactoryError: Error {
        case pixels
        case destination
        case encode
    }

    /// 生成第 index 张合成 HEIF：对角渐变 + 一条亮对角线 + index 决定的色相偏移，
    /// 每张唯一且跨运行确定（同 index 同像素）。
    static func makeHEIF(index: Int, width: Int = SyntheticCapture.width, height: Int = SyntheticCapture.height) throws -> Data {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        let bias = UInt8(truncatingIfNeeded: index * 37)
        for y in 0..<height {
            for x in 0..<width {
                let base = (y * width + x) * 4
                let diagonal = abs(x - y * width / max(height, 1)) < 3
                px[base + 0] = UInt8(truncatingIfNeeded: x * 255 / max(width - 1, 1)) &+ bias
                px[base + 1] = UInt8(truncatingIfNeeded: y * 255 / max(height - 1, 1))
                px[base + 2] = 96 &+ bias
                if diagonal {
                    px[base + 0] = 240
                    px[base + 1] = 235
                    px[base + 2] = 220
                }
            }
        }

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
        else { throw FactoryError.pixels }

        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil)
        else { throw FactoryError.destination }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.encode }
        return out as Data
    }

    /// 包装为一次「拍摄」产物（竖幅、正向方向）。
    static func photo(index: Int) -> CapturedPhoto? {
        guard let data = try? makeHEIF(index: index) else { return nil }
        return CapturedPhoto(
            data: data,
            orientation: 1,
            width: Int32(width),
            height: Int32(height)
        )
    }
}
