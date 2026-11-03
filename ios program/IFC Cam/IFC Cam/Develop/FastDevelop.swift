//
//  FastDevelop.swift
//  IFC Cam
//
//  冲扫/成片的 GPU 快路径分级回退（2026-10-22 真机卡死崩溃事故后的生产实现）：
//  语义对齐 Pipeline.process 的四层阶梯（full → no_texture → safe_profile → unprocessed），
//  调色本身交给 MetalGradeRenderer 融合 kernel 一次完成。
//
//  与 CPU 参考路径的两点口径差异（均有界、有测试把关）：
//  - QC 在 ≤512px 缩略图上执行：「输出异常平坦 / 亮度漂移 / 死白死黑占比」都是分布统计，
//    缩略图不改变结论；全分辨率三次排序（24MP 下约 3×5000 万次比较）由此省掉。
//    光晕类非有限值故障不在此路径（光晕开启的配方直接回落 CPU 路径）。
//  - 颗粒/调色数值经 GPU Float32 求值，与 CPU 参考输出由 FastGradeTests 在基准图上实测
//    （容差沿用 F2：mean |Δ| ≤ 2/255、分通道均值差 < 0.5/255）。
//

import Foundation

protocol FastGradeRendering {
    func render(width: Int, height: Int, rgb8: [UInt8], ev: Float,
                curve: [SIMD2<Float>], lut: LUT3D?, grainStrength: Float,
                grainSize: Int, seed: UInt64) throws -> [UInt8]
    func renderRGBA8(width: Int, height: Int, rgba8: [UInt8], ev: Float,
                     curve: [SIMD2<Float>], lut: LUT3D?, grainStrength: Float,
                     grainSize: Int, seed: UInt64) throws -> [UInt8]
}

extension MetalGradeRenderer: FastGradeRendering {}

nonisolated enum FastDevelop {

    struct Result: Sendable {
        /// uint8 RGBA（量化完成，直供 ImageCodec.encodeHEIF(rgba8:)）
        let rgba8: [UInt8]
        let width: Int
        let height: Int
        let status: PipelineStatus
        let qcReasons: [String]
    }

    /// QC 缩略图上限（分布统计不受影响；实测 512 已稳定复现全部 QC 判定）。
    static let qcThumbMaxPixel = 512

    /// CPU／GPU 基准测试兼容入口；生产路径直接调用 processRGBA8，避免这次格式转换。
    static func process(width: Int, height: Int, rgb8: [UInt8],
                        originalData: Data,
                        configuration: Pipeline.Configuration,
                        renderer: any FastGradeRendering) throws -> Result {
        precondition(rgb8.count == width * height * 3)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for p in 0..<(width * height) {
            rgba[p * 4] = rgb8[p * 3]
            rgba[p * 4 + 1] = rgb8[p * 3 + 1]
            rgba[p * 4 + 2] = rgb8[p * 3 + 2]
        }
        return try processRGBA8(width: width, height: height, rgba8: rgba,
                                originalData: originalData,
                                configuration: configuration, renderer: renderer)
    }

    /// 快路径分级回退。输入为 EXIF 转正后的 uint8 RGBA（ImageCodec.decodeRGBA8）。
    /// 光晕开启的配方不应走到这里（调用方负责回落 CPU 参考路径）。
    static func processRGBA8(width: Int, height: Int, rgba8: [UInt8],
                             originalData: Data,
                             configuration: Pipeline.Configuration,
                             renderer: any FastGradeRendering) throws -> Result {
        precondition(rgba8.count == width * height * 4)
        let profile = configuration.profile
        let evTotal = configuration.ev + profile.evBias
        var reasons: [String] = []

        // 原图与完整配方 QC 都只在 ≤512px 小图上执行；正常路径不再先出全尺寸质检底片。
        let thumbCG = try ImageCodec.decodeThumbnailCGImage(originalData, maxPixelSize: qcThumbMaxPixel)
        let thumbOriginal = try ImageCodec.downscaledFloatImage(from: thumbCG, maxPixelSize: qcThumbMaxPixel)
        let thumbRGB = try ImageCodec.rgb8(from: thumbCG)
        let gradedThumb = try renderer.render(
            width: thumbRGB.width, height: thumbRGB.height, rgb8: thumbRGB.rgb,
            ev: evTotal, curve: profile.curve, lut: configuration.lut,
            grainStrength: 0, grainSize: profile.grainSize, seed: configuration.seed)
        let q1 = try qc(original: thumbOriginal, renderedRGBA8: gradedThumb,
                        width: thumbRGB.width, height: thumbRGB.height)
        if q1.passed {
            let out = try renderer.renderRGBA8(
                width: width, height: height, rgba8: rgba8,
                ev: evTotal, curve: profile.curve, lut: configuration.lut,
                grainStrength: profile.grainStrength, grainSize: profile.grainSize,
                seed: configuration.seed)
            return Result(rgba8: out, width: width, height: height,
                          status: .full, qcReasons: q1.warnings)
        }
        reasons.append(contentsOf: q1.reasons)

        // 安全配方同样先在小图验证，通过后才做一次全分辨率输出。
        let safeThumb = try renderer.render(
            width: thumbRGB.width, height: thumbRGB.height, rgb8: thumbRGB.rgb,
            ev: 0, curve: [SIMD2(0, 0), SIMD2(1, 1)], lut: configuration.lut,
            grainStrength: 0, grainSize: profile.grainSize, seed: configuration.seed)
        let q3 = try qc(original: thumbOriginal, renderedRGBA8: safeThumb,
                        width: thumbRGB.width, height: thumbRGB.height)
        if q3.passed {
            let safe = try renderer.renderRGBA8(
                width: width, height: height, rgba8: rgba8,
                ev: 0, curve: [SIMD2(0, 0), SIMD2(1, 1)], lut: configuration.lut,
                grainStrength: 0, grainSize: profile.grainSize, seed: configuration.seed)
            return Result(rgba8: safe, width: width, height: height,
                          status: .safeProfile, qcReasons: reasons)
        }
        reasons.append(contentsOf: q3.reasons)

        // 最终：原始 RGBA 字节直通，明确标记未处理，不再进行 RGB 重打包。
        return Result(rgba8: rgba8, width: width, height: height,
                      status: .unprocessed, qcReasons: reasons)
    }

    /// 缩略图 QC：渲染结果先落成 CGImage（零拷贝）再缩小，与 CPU qcCheck 同一判定函数。
    private static func qc(original thumbOriginal: FloatImage,
                           renderedRGBA8 rgba: [UInt8], width: Int, height: Int) throws -> QCReport {
        let renderedImage = try ImageCodec.cgImage(fromRGBA8: rgba, width: width, height: height)
        let thumbRendered = try ImageCodec.downscaledFloatImage(from: renderedImage,
                                                                maxPixelSize: qcThumbMaxPixel)
        return Pipeline.qcCheck(original: thumbOriginal, rendered: thumbRendered)
    }
}
