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

    /// 快路径分级回退。输入为 EXIF 转正后的 uint8 RGB（ImageCodec.decodeRGB8）。
    /// 光晕开启的配方不应走到这里（调用方负责回落 CPU 参考路径）。
    static func process(width: Int, height: Int, rgb8: [UInt8],
                        originalData: Data,
                        configuration: Pipeline.Configuration,
                        renderer: MetalGradeRenderer) throws -> Result {
        let profile = configuration.profile
        let evTotal = configuration.ev + profile.evBias
        var reasons: [String] = []

        // 原图缩略图：直接由原始数据经 ImageIO 缩解码（EXIF 转正），不再碰全尺寸缓冲
        let thumbOriginal = try ImageCodec.downscaledFloatImage(
            from: ImageCodec.decodeThumbnailCGImage(originalData, maxPixelSize: qcThumbMaxPixel),
            maxPixelSize: qcThumbMaxPixel)

        // 第一级：完整调色（QC 在颗粒前执行，先出无颗粒底片做质检）
        let graded = try renderer.render(width: width, height: height, rgb8: rgb8,
                                         ev: evTotal, curve: profile.curve, lut: configuration.lut,
                                         grainStrength: 0, grainSize: profile.grainSize,
                                         seed: configuration.seed)
        let q1 = try qc(original: thumbOriginal, renderedRGBA8: graded, width: width, height: height)
        if q1.passed {
            var out = graded
            if profile.grainStrength > 0 {
                out = try renderer.render(width: width, height: height, rgb8: rgb8,
                                          ev: evTotal, curve: profile.curve, lut: configuration.lut,
                                          grainStrength: profile.grainStrength,
                                          grainSize: profile.grainSize, seed: configuration.seed)
            }
            return Result(rgba8: out, width: width, height: height,
                          status: .full, qcReasons: q1.warnings)
        }
        reasons.append(contentsOf: q1.reasons)

        // 第二级：去质感层——光晕不在此路径，无颗粒底片即第二级输出（与 CPU 版同图同质检）
        let q2 = try qc(original: thumbOriginal, renderedRGBA8: graded, width: width, height: height)
        if q2.passed {
            return Result(rgba8: graded, width: width, height: height,
                          status: .noTexture, qcReasons: reasons)
        }
        reasons.append(contentsOf: q2.reasons)

        // 第三级：安全配方——恒等曲线、无 EV 偏移、仅 LUT
        let safe = try renderer.render(width: width, height: height, rgb8: rgb8,
                                       ev: 0, curve: [SIMD2(0, 0), SIMD2(1, 1)],
                                       lut: configuration.lut,
                                       grainStrength: 0, grainSize: profile.grainSize,
                                       seed: configuration.seed)
        let q3 = try qc(original: thumbOriginal, renderedRGBA8: safe, width: width, height: height)
        if q3.passed {
            return Result(rgba8: safe, width: width, height: height,
                          status: .safeProfile, qcReasons: reasons)
        }
        reasons.append(contentsOf: q3.reasons)

        // 最终：原图字节直通打包（不经浮点往返），明确标记未处理
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for p in 0..<(width * height) {
            rgba[p * 4] = rgb8[p * 3]
            rgba[p * 4 + 1] = rgb8[p * 3 + 1]
            rgba[p * 4 + 2] = rgb8[p * 3 + 2]
        }
        return Result(rgba8: rgba, width: width, height: height,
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
