//
//  BaselineSupport.swift
//  FilmProtoTests
//
//  F2 基准数据访问：用 #filePath 推导仓库根再拼路径读取
//  （基准与配方资源不拷进测试 bundle）。
//

import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
@testable import FilmProto

enum BaselineError: Error, Equatable {
    case pngDecodeFailed(String)
    case contextCreationFailed(String)
    case missingFile(String)
}

/// 仓库根目录：本文件位于 <repo>/ios program/FilmProto/FilmProtoTests/
let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // FilmProtoTests
    .deletingLastPathComponent()   // FilmProto（工程目录）
    .deletingLastPathComponent()   // ios program
    .deletingLastPathComponent()   // 仓库根

/// 工程内原样拷贝的配方/LUT 资源（随同步组打包，测试直接读工作区副本）
let bundledFilmsDir = repoRoot
    .appendingPathComponent("ios program")
    .appendingPathComponent("FilmProto")
    .appendingPathComponent("FilmProto")
    .appendingPathComponent("Resources")
    .appendingPathComponent("Films")

/// 交接基准：inputs/ 与 nograin/
let referenceDir = repoRoot
    .appendingPathComponent("交接文档")
    .appendingPathComponent("iOS基准")

let baselineCases = ["gradient", "low_light", "high_key", "backlight", "skin_tone_patch",
                     "saturated", "grayscale", "checker", "cool_warm", "warm_patch"]

let baselineSeed: UInt64 = 20261019
let filmIDs = ["nuanyang400", "qingri100", "moji400"]

func caseFileName(_ index: Int) -> String {
    String(format: "%02d_%@.png", index, baselineCases[index])
}

/// 读取 PNG 为 RGB8（sRGB 空间，无颜色管理转换；PIL 生成的 PNG 不带 ICC/gAMA）
/// iOS 的 CGBitmapContext 不支持 24bpp RGB，故按 32bpp RGBX 绘制后抽掉 X 通道。
func loadPNGRGB8(_ url: URL) throws -> (width: Int, height: Int, rgb: [UInt8]) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw BaselineError.pngDecodeFailed(url.path)
    }
    let width = image.width
    let height = image.height
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: &rgba, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw BaselineError.contextCreationFailed(url.path) }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    var rgb = [UInt8](repeating: 0, count: width * height * 3)
    for p in 0..<(width * height) {
        rgb[p * 3] = rgba[p * 4]
        rgb[p * 3 + 1] = rgba[p * 4 + 1]
        rgb[p * 3 + 2] = rgba[p * 4 + 2]
    }
    return (width, height, rgb)
}

func loadBaselineInput(_ index: Int) throws -> FloatImage {
    let url = referenceDir.appendingPathComponent("inputs").appendingPathComponent(caseFileName(index))
    let (w, h, rgb) = try loadPNGRGB8(url)
    return FloatImage(width: w, height: h, rgb8: rgb)
}

func loadNograinReference(film: String, index: Int) throws -> (width: Int, height: Int, rgb: [UInt8]) {
    let url = referenceDir.appendingPathComponent("nograin")
        .appendingPathComponent(film).appendingPathComponent(caseFileName(index))
    return try loadPNGRGB8(url)
}

/// 从工程资源目录加载配方（可选关颗粒，对应 build_ios_reference_nograin.py 的覆盖）
func loadBundledProfile(_ id: String, grainDisabled: Bool = false) throws -> FilmProfile {
    let url = bundledFilmsDir.appendingPathComponent("\(id).yaml")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        throw BaselineError.missingFile(url.path)
    }
    var profile = try Profiles.load(yaml: text)
    if grainDisabled { profile.grainStrength = 0 }
    return profile
}

func loadBundledLUT(_ fileName: String) throws -> LUT3D {
    let url = bundledFilmsDir.appendingPathComponent(fileName)
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        throw BaselineError.missingFile(url.path)
    }
    return try LUTParser.parse(text)
}

func sha256Hex(of url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// uint8 域对比统计
struct ParityStats {
    var meanAbsDiff: Double = 0          // 全通道平均绝对差（uint8 单位）
    var perChannelMeanDiff = [Double](repeating: 0, count: 3)  // 有符号均值差
    var maxAbsDiff = 0
}

func compareRGB8(_ a: [UInt8], _ b: [UInt8]) -> ParityStats {
    precondition(a.count == b.count)
    var stats = ParityStats()
    var sumAbs = 0
    var sumSigned = [0, 0, 0]
    for i in 0..<a.count {
        let d = Int(a[i]) - Int(b[i])
        sumAbs += abs(d)
        sumSigned[i % 3] += d
        if abs(d) > stats.maxAbsDiff { stats.maxAbsDiff = abs(d) }
    }
    let pixels = Double(a.count / 3)
    stats.meanAbsDiff = Double(sumAbs) / Double(a.count)
    for c in 0..<3 { stats.perChannelMeanDiff[c] = Double(sumSigned[c]) / pixels }
    return stats
}
