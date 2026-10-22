//
//  FormatMatrixMediaTests.swift
//  IFC CamTests
//
//  格式矩阵 iOS 核对 C 项：HEIC 与 RAW/DNG 解码路径验证。
//  HEIC 用 ImageIO 在测试内现场编码生成素材（不把私人照片嵌入测试资源），
//  再经 ImageCodec.decode 解码断言尺寸、方向与像素走向；
//  缩略图路径（kCGImageSourceCreateThumbnailWithTransform）作 ImageIO 官方转正参照。
//  RAW/DNG：仓库内无样本时本测试空转通过，验收记录如实标注「素材缺失待用户提供」；
//  用户把 .dng/.cr2/.nef/.arw 放入 参考素材/ 后本测试自动生效。
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import IFC_Cam

@Suite("格式矩阵 C 项：HEIC 与 RAW 解码核对")
struct FormatMatrixMediaTests {

    private enum FactoryError: Error {
        case creationFailed
    }

    // MARK: - 素材工厂

    /// 非对称渐变：R=x/(w-1)，G=y/(h-1)，B=0.25（四角取值两两不同，可判方向）。
    private func gradient(width: Int, height: Int) -> FloatImage {
        var pixels = [Float](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            for x in 0..<width {
                let base = (y * width + x) * 3
                pixels[base] = Float(x) / Float(max(width - 1, 1))
                pixels[base + 1] = Float(y) / Float(max(height - 1, 1))
                pixels[base + 2] = 0.25
            }
        }
        return FloatImage(width: width, height: height, pixels: pixels)
    }

    /// ImageIO 现场编码 HEIC，携带指定 EXIF 方向（1=up，3=down/180°，6=right/顺 90°）。
    private func makeHEIF(_ image: FloatImage, orientation: Int) throws -> Data {
        let rgb = image.quantizedRGB8()
        var rgba = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for pixel in 0..<(image.width * image.height) {
            rgba[pixel * 4] = rgb[pixel * 3]
            rgba[pixel * 4 + 1] = rgb[pixel * 3 + 1]
            rgba[pixel * 4 + 2] = rgb[pixel * 3 + 2]
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cgImage = CGImage(
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                output, UTType.heic.identifier as CFString, 1, nil)
        else { throw FactoryError.creationFailed }
        let properties = [kCGImagePropertyOrientation as String: orientation] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)
        guard CGImageDestinationFinalize(destination) else { throw FactoryError.creationFailed }
        return output as Data
    }

    private func channel(_ image: FloatImage, x: Int, y: Int, _ c: Int) -> Float {
        image.pixels[(y * image.width + x) * 3 + c]
    }

    /// HEIC 有损，抽样容差 ±0.08（≈ ±20/255）。
    private let tol: Float = 0.08

    // MARK: - C1 HEIC

    @Test("HEIC 现场编码→解码（方向 up）：尺寸不变，抽样像素在容差内")
    func heicRoundtripUp() throws {
        let source = gradient(width: 32, height: 24)
        let data = try makeHEIF(source, orientation: 1)
        #expect(!data.isEmpty)
        let decoded = try ImageCodec.decode(data)
        #expect(decoded.width == 32 && decoded.height == 24)
        // 四角 + 中心抽样
        for (x, y) in [(2, 2), (29, 2), (2, 21), (29, 21), (16, 12)] {
            let expectR = Float(x) / 31.0
            let expectG = Float(y) / 23.0
            #expect(abs(channel(decoded, x: x, y: y, 0) - expectR) < tol,
                    "(\(x),\(y)) R 期望≈\(expectR)，实际 \(channel(decoded, x: x, y: y, 0))")
            #expect(abs(channel(decoded, x: x, y: y, 1) - expectG) < tol,
                    "(\(x),\(y)) G 期望≈\(expectG)，实际 \(channel(decoded, x: x, y: y, 1))")
            #expect(abs(channel(decoded, x: x, y: y, 2) - 0.25) < tol)
        }
    }

    // 注：方向用例采用 64×48 素材——8×6 级别的 HEIC 会被 HEVC 填充/子采样，
    // 像素级断言不可靠（W10 用 8×6 只断尺寸，不断像素）。

    @Test("HEIC EXIF=6（竖拍）：成片宽高互换，像素走向符合 90° 顺时针转正")
    func heicOrientation6() throws {
        let srcW = 64, srcH = 48
        let source = gradient(width: srcW, height: srcH)
        let data = try makeHEIF(source, orientation: 6)
        let decoded = try ImageCodec.decode(data)
        // 转正后 48 宽 64 高
        #expect(decoded.width == srcH && decoded.height == srcW,
                "EXIF=6 应为 \(srcH)×\(srcW)，实际 \(decoded.width)×\(decoded.height)")
        // EXIF 6 = 存储图顺时针转 90° 显示：new(x,y) = old(y, H-1-x)
        // 离边 2px 抽样，规避编码边缘混合
        for (x, y) in [(2, 2), (srcH - 3, 2), (2, srcW - 3), (srcH - 3, srcW - 3), (srcH / 2, srcW / 2)] {
            let ox = y, oy = srcH - 1 - x
            let expectR = Float(ox) / Float(srcW - 1)
            let expectG = Float(oy) / Float(srcH - 1)
            #expect(abs(channel(decoded, x: x, y: y, 0) - expectR) < tol,
                    "(\(x),\(y)) R 期望≈\(expectR)，实际 \(channel(decoded, x: x, y: y, 0))")
            #expect(abs(channel(decoded, x: x, y: y, 1) - expectG) < tol,
                    "(\(x),\(y)) G 期望≈\(expectG)，实际 \(channel(decoded, x: x, y: y, 1))")
        }
        // 与 ImageIO 官方转正（缩略图路径）抽样一致
        let reference = try ImageCodec.decodeThumbnail(data, maxPixelSize: srcW)
        #expect(reference.width == decoded.width && reference.height == decoded.height)
        for (x, y) in [(srcH / 2, srcW / 2), (4, 40), (40, 8)] {
            for ch in 0..<3 {
                #expect(abs(channel(decoded, x: x, y: y, ch) - channel(reference, x: x, y: y, ch)) < tol)
            }
        }
    }

    @Test("HEIC EXIF=3（倒置 180°）：尺寸不变，像素走向符合 180° 转正")
    func heicOrientation3() throws {
        let srcW = 64, srcH = 48
        let source = gradient(width: srcW, height: srcH)
        let data = try makeHEIF(source, orientation: 3)
        let decoded = try ImageCodec.decode(data)
        #expect(decoded.width == srcW && decoded.height == srcH)
        // new(x,y) = old(W-1-x, H-1-y)
        for (x, y) in [(2, 2), (srcW - 3, 2), (2, srcH - 3), (srcW - 3, srcH - 3), (srcW / 2, srcH / 2)] {
            let ox = srcW - 1 - x, oy = srcH - 1 - y
            let expectR = Float(ox) / Float(srcW - 1)
            let expectG = Float(oy) / Float(srcH - 1)
            #expect(abs(channel(decoded, x: x, y: y, 0) - expectR) < tol,
                    "(\(x),\(y)) R 期望≈\(expectR)，实际 \(channel(decoded, x: x, y: y, 0))")
            #expect(abs(channel(decoded, x: x, y: y, 1) - expectG) < tol,
                    "(\(x),\(y)) G 期望≈\(expectG)，实际 \(channel(decoded, x: x, y: y, 1))")
        }
    }

    @Test("HEIC 全部 8 种 EXIF 方向：全分辨率解码与 ImageIO 官方转正逐点一致")
    func heicAllOrientationsMatchImageIO() throws {
        let srcW = 64, srcH = 48
        let source = gradient(width: srcW, height: srcH)
        for orientation in 1...8 {
            let data = try makeHEIF(source, orientation: orientation)
            let decoded = try ImageCodec.decode(data)
            let reference = try ImageCodec.decodeThumbnail(data, maxPixelSize: srcW)
            #expect(decoded.width == reference.width && decoded.height == reference.height,
                    "方向 \(orientation)：尺寸 \(decoded.width)×\(decoded.height) vs 参照 \(reference.width)×\(reference.height)")
            guard decoded.width == reference.width, decoded.height == reference.height else { continue }
            // 内圈 5 点抽样（含镜像方向的角落与中心）
            let samples = [(2, 2), (decoded.width - 3, 2), (2, decoded.height - 3),
                           (decoded.width - 3, decoded.height - 3), (decoded.width / 2, decoded.height / 2)]
            for (x, y) in samples {
                for ch in 0..<3 {
                    #expect(abs(channel(decoded, x: x, y: y, ch) - channel(reference, x: x, y: y, ch)) < tol,
                            "方向 \(orientation) (\(x),\(y)) ch\(ch)：\(channel(decoded, x: x, y: y, ch)) vs 参照 \(channel(reference, x: x, y: y, ch))")
                }
            }
        }
    }

    // MARK: - C2 RAW/DNG

    @Test("RAW/DNG 解码：参考素材有样本则验证，无则空转（验收记录标注素材缺失）")
    func rawDNGDecode() throws {
        // 由本文件编译期路径推导仓库根：…/ios program/IFC Cam/IFC CamTests/本文件 → 上三级
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // IFC CamTests
            .deletingLastPathComponent()  // IFC Cam
            .deletingLastPathComponent()  // ios program
            .deletingLastPathComponent()  // 仓库根
        let materialDir = repoRoot.appendingPathComponent("参考素材", isDirectory: true)
        let rawExts: Set<String> = ["dng", "raw", "cr2", "cr3", "nef", "arw", "orf", "rw2"]
        let samples = (try? FileManager.default.contentsOfDirectory(
            at: materialDir, includingPropertiesForKeys: nil))?
            .filter { rawExts.contains($0.pathExtension.lowercased()) } ?? []
        guard let sample = samples.first else {
            // 素材缺失待用户提供：空转通过，不伪造 RAW 验证结论
            return
        }
        let data = try Data(contentsOf: sample)
        let decoded = try ImageCodec.decode(data)
        #expect(decoded.width > 0 && decoded.height > 0)
        #expect(decoded.pixels.count == decoded.width * decoded.height * 3)
    }
}
