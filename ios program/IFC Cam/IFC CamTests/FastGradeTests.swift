//
//  FastGradeTests.swift
//  IFC CamTests
//
//  2026-10-22 冲洗卡死崩溃事故后的 GPU 融合成片路径验收：
//  FastDevelop + MetalGradeRenderer 对 CPU 参考（Pipeline.process）在 F2 基准图上实测
//  一致（容差沿用交接清单：mean |Δ| ≤ 2/255、分通道均值差 < 0.5/255），含颗粒全管线；
//  另验确定性、EV 语义与分级回退阶梯。Metal 不可用时按纪律报错，不静默跳过。
//

import Foundation
import Metal
import Testing
@testable import IFC_Cam

@Suite("冲扫 GPU 融合管线（2026-10-22 卡死事故修复）")
struct FastGradeTests {

    private func requireRenderer() throws -> MetalGradeRenderer {
        guard let renderer = MetalGradeRenderer.shared else {
            throw MetalGradeError.deviceUnavailable   // 与 PipelineParityTests 同一纪律：不静默跳过
        }
        return renderer
    }

    private static func stripRGBA(_ rgba: [UInt8]) -> [UInt8] {
        var rgb = [UInt8](repeating: 0, count: rgba.count / 4 * 3)
        for p in 0..<(rgba.count / 4) {
            rgb[p * 3] = rgba[p * 4]
            rgb[p * 3 + 1] = rgba[p * 4 + 1]
            rgb[p * 3 + 2] = rgba[p * 4 + 2]
        }
        return rgb
    }

    private func inputURL(_ index: Int) -> URL {
        referenceDir.appendingPathComponent("inputs").appendingPathComponent(caseFileName(index))
    }

    // MARK: 与 CPU 参考输出一致（开颗粒全管线）

    @Test("开颗粒全管线：快路径 vs CPU 参考（3 卷 × 10 基准图，F2 容差）", arguments: filmIDs)
    func fastMatchesCPUWithGrain(film: String) throws {
        let renderer = try requireRenderer()
        let profile = try loadBundledProfile(film)              // 颗粒开（生产口径）
        let lut = try loadBundledLUT(profile.lutFile!)
        let config = Pipeline.Configuration(profile: profile, lut: lut, ev: 0, seed: baselineSeed)

        var worstMean = 0.0
        var worstShift = 0.0
        var worstMax = 0
        for i in 0..<baselineCases.count {
            let (w, h, rgb) = try loadPNGRGB8(inputURL(i))
            let cpu = Pipeline.process(FloatImage(width: w, height: h, rgb8: rgb),
                                       configuration: config)
            #expect(cpu.status == .full, "\(film)/\(baselineCases[i]) CPU 状态 \(cpu.status)")
            let fast = try FastDevelop.process(width: w, height: h, rgb8: rgb,
                                               originalData: Data(contentsOf: inputURL(i)),
                                               configuration: config, renderer: renderer)
            #expect(fast.status == .full,
                    "\(film)/\(baselineCases[i]) 快路径状态 \(fast.status)：\(fast.qcReasons)")
            let stats = compareRGB8(Self.stripRGBA(fast.rgba8), cpu.image.quantizedRGB8())
            #expect(stats.meanAbsDiff <= 2.0,
                    "\(film)/\(baselineCases[i]) mean |Δ| \(stats.meanAbsDiff) 超容差 2.0（uint8）")
            for c in 0..<3 {
                #expect(abs(stats.perChannelMeanDiff[c]) < 0.5,
                        "\(film)/\(baselineCases[i]) 通道 \(c) 均值差 \(stats.perChannelMeanDiff[c]) 超容差")
            }
            worstMean = max(worstMean, stats.meanAbsDiff)
            worstShift = max(worstShift, stats.perChannelMeanDiff.map(abs).max()!)
            worstMax = max(worstMax, stats.maxAbsDiff)
        }
        let summary = "[FastGrade] \(film): 最差 mean |Δ| = \(worstMean)，最大单像素 |Δ| = \(worstMax)，"
            + "最大分通道均值差 = \(worstShift)（均 uint8 单位）"
        print(summary)
        Attachment.record(summary, named: "fastgrade-\(film).txt")
    }

    // MARK: 确定性

    @Test("同种子输出逐位相同，不同种子改变颗粒")
    func determinism() throws {
        let renderer = try requireRenderer()
        let (w, h, rgb) = try loadPNGRGB8(inputURL(0))
        let profile = try loadBundledProfile("moji400")         // 颗粒最重（0.04/4）
        let lut = try loadBundledLUT(profile.lutFile!)
        let data = try Data(contentsOf: inputURL(0))
        let a = try FastDevelop.process(width: w, height: h, rgb8: rgb, originalData: data,
                                        configuration: .init(profile: profile, lut: lut, ev: 0,
                                                             seed: baselineSeed),
                                        renderer: renderer)
        let b = try FastDevelop.process(width: w, height: h, rgb8: rgb, originalData: data,
                                        configuration: .init(profile: profile, lut: lut, ev: 0,
                                                             seed: baselineSeed),
                                        renderer: renderer)
        #expect(a.rgba8 == b.rgba8, "同种子应逐位相同")
        let c = try FastDevelop.process(width: w, height: h, rgb8: rgb, originalData: data,
                                        configuration: .init(profile: profile, lut: lut, ev: 0,
                                                             seed: baselineSeed &+ 1),
                                        renderer: renderer)
        #expect(a.rgba8 != c.rgba8, "不同种子应改变颗粒输出")
    }

    // MARK: EV 语义（快路径 shader 与 CPU applyEV 同公式）

    @Test("EV 一致性：±1EV 下快路径与 CPU 参考输出逐字节一致（±1）", arguments: [Float(-1), Float(1)])
    func evConsistency(ev: Float) throws {
        let renderer = try requireRenderer()
        var profile = try loadBundledProfile("nuanyang400")
        profile.curve = [SIMD2(0, 0), SIMD2(1, 1)]
        profile.grainStrength = 0
        profile.evBias = 0
        let gray: UInt8 = 128
        let w = 8, h = 8
        let rgb = [UInt8](repeating: gray, count: w * h * 3)
        let config = Pipeline.Configuration(profile: profile, lut: nil, ev: ev, seed: baselineSeed)
        let cpu = Pipeline.process(FloatImage(width: w, height: h, rgb8: rgb), configuration: config)
        // 恒值图 QC 的「原图有内容」门槛会跳过压平判定，两条路径都应 full
        #expect(cpu.status == .full)
        let png = try ImageCodec.encodeHEIF(FloatImage(width: w, height: h, rgb8: rgb))
        let fast = try FastDevelop.process(width: w, height: h, rgb8: rgb, originalData: png,
                                           configuration: config, renderer: renderer)
        #expect(fast.status == .full)
        let cpuByte = Int(cpu.image.quantizedRGB8()[0])
        let fastByte = Int(fast.rgba8[0])
        #expect(abs(fastByte - cpuByte) <= 1, "EV \(ev)：快路径 \(fastByte) vs CPU \(cpuByte)")
    }

    // MARK: 分级回退（语义对齐 CPU 阶梯）

    @Test("压平曲线 → safe_profile；恒值 LUT → unprocessed 且原图字节直通")
    func fallbackLadder() throws {
        let renderer = try requireRenderer()
        let (w, h, rgb) = try loadPNGRGB8(inputURL(0))
        let data = try Data(contentsOf: inputURL(0))

        var flat = try loadBundledProfile("nuanyang400", grainDisabled: true)
        flat.curve = [SIMD2(0, 0.5), SIMD2(1, 0.5)]
        let lut = try loadBundledLUT(flat.lutFile!)
        let safe = try FastDevelop.process(
            width: w, height: h, rgb8: rgb, originalData: data,
            configuration: .init(profile: flat, lut: lut, ev: 0, seed: baselineSeed),
            renderer: renderer)
        #expect(safe.status == .safeProfile)
        #expect(safe.qcReasons.allSatisfy { $0.contains("输出异常平坦") })
        // 安全配方去除曲线和 EV，但保留 LUT；快路径应对齐同一语义的 CPU 参考。
        let expected = Pipeline.process(
            FloatImage(width: w, height: h, rgb8: rgb),
            configuration: .init(profile: flat, lut: lut, ev: 0, seed: baselineSeed))
        #expect(expected.status == .safeProfile)
        let safeStats = compareRGB8(Self.stripRGBA(safe.rgba8), expected.image.quantizedRGB8())
        #expect(safeStats.meanAbsDiff <= 1.0, "safe_profile 应对齐 CPU 参考，mean |Δ| \(safeStats.meanAbsDiff)")

        let constantLUT = LUT3D(size: 2, data: [Float](repeating: 0.5, count: 2 * 2 * 2 * 3))
        let dead = try FastDevelop.process(
            width: w, height: h, rgb8: rgb, originalData: data,
            configuration: .init(profile: flat, lut: constantLUT, ev: 0, seed: baselineSeed),
            renderer: renderer)
        #expect(dead.status == .unprocessed)
        #expect(Self.stripRGBA(dead.rgba8) == rgb, "unprocessed 必须逐字节直通原图")
        #expect(dead.qcReasons.count >= 2, "完整配方与安全配方两轮失败原因都应保留：\(dead.qcReasons)")
    }

    // MARK: 无 LUT / 无颗粒直通

    @Test("恒等配置（无 LUT、恒等曲线、无 EV、无颗粒）输出 = 原图字节")
    func identityPassthrough() throws {
        let renderer = try requireRenderer()
        let (w, h, rgb) = try loadPNGRGB8(inputURL(0))
        var profile = try loadBundledProfile("nuanyang400")
        profile.curve = [SIMD2(0, 0), SIMD2(1, 1)]
        profile.grainStrength = 0
        profile.evBias = 0
        let out = try renderer.render(width: w, height: h, rgb8: rgb,
                                      ev: 0, curve: profile.curve, lut: nil,
                                      grainStrength: 0, grainSize: 1, seed: 0)
        #expect(Self.stripRGBA(out) == rgb, "恒等配置应逐字节直通")
    }

    @Test("生产 RGBA 解码与 RGB 解码逐像素一致")
    func rgbaDecodeMatchesRGB() throws {
        let data = try Data(contentsOf: inputURL(0))
        let rgb = try ImageCodec.decodeRGB8(data)
        let rgba = try ImageCodec.decodeRGBA8(data)
        #expect(rgba.width == rgb.width && rgba.height == rgb.height)
        #expect(rgba.rgba.count == rgba.width * rgba.height * 4)
        for p in 0..<(rgb.width * rgb.height) {
            #expect(rgba.rgba[p * 4] == rgb.rgb[p * 3])
            #expect(rgba.rgba[p * 4 + 1] == rgb.rgb[p * 3 + 1])
            #expect(rgba.rgba[p * 4 + 2] == rgb.rgb[p * 3 + 2])
            #expect(rgba.rgba[p * 4 + 3] == 255)
        }
    }

    @Test("RGBA 恒等配置输出与输入逐字节一致")
    func rgbaIdentityPassthrough() throws {
        let renderer = try requireRenderer()
        let decoded = try ImageCodec.decodeRGBA8(Data(contentsOf: inputURL(0)))
        let out = try renderer.renderRGBA8(
            width: decoded.width, height: decoded.height, rgba8: decoded.rgba,
            ev: 0, curve: [SIMD2(0, 0), SIMD2(1, 1)], lut: nil,
            grainStrength: 0, grainSize: 1, seed: 0)
        #expect(out == decoded.rgba)
    }

    @Test("三款胶卷颗粒减半，颗粒尺寸与 LUT 资源不变")
    func productionGrainStrengths() throws {
        let expected = [
            "nuanyang400": (strength: Float(0.02), size: 3, lut: "nuanyang400.cube"),
            "qingri100": (strength: Float(0.01), size: 2, lut: "qingri100.cube"),
            "moji400": (strength: Float(0.04), size: 4, lut: "moji400.cube")
        ]
        for (film, target) in expected {
            let profile = try loadBundledProfile(film)
            #expect(profile.grainStrength == target.strength, "\(film) 颗粒强度")
            #expect(profile.grainSize == target.size, "\(film) 颗粒尺寸不变")
            #expect(profile.lutFile == target.lut, "\(film) LUT 不变")
        }
    }

    private final class RenderSpy: FastGradeRendering, @unchecked Sendable {
        private(set) var fullSizeCalls = 0

        func render(width: Int, height: Int, rgb8: [UInt8], ev: Float,
                    curve: [SIMD2<Float>], lut: LUT3D?, grainStrength: Float,
                    grainSize: Int, seed: UInt64) throws -> [UInt8] {
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for p in 0..<(width * height) {
                rgba[p * 4] = rgb8[p * 3]
                rgba[p * 4 + 1] = rgb8[p * 3 + 1]
                rgba[p * 4 + 2] = rgb8[p * 3 + 2]
            }
            return rgba
        }

        func renderRGBA8(width: Int, height: Int, rgba8: [UInt8], ev: Float,
                         curve: [SIMD2<Float>], lut: LUT3D?, grainStrength: Float,
                         grainSize: Int, seed: UInt64) throws -> [UInt8] {
            if width * height > FastDevelop.qcThumbMaxPixel * FastDevelop.qcThumbMaxPixel {
                fullSizeCalls += 1
            }
            return rgba8
        }
    }

    @Test("正常带颗粒路径只做一次全分辨率渲染")
    func normalPathRendersFullResolutionOnce() throws {
        let (sourceW, sourceH, sourceRGB) = try loadPNGRGB8(inputURL(0))
        let w = sourceW * 8, h = sourceH * 8
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                let source = ((y % sourceH) * sourceW + (x % sourceW)) * 3
                let target = (y * w + x) * 3
                rgb[target] = sourceRGB[source]
                rgb[target + 1] = sourceRGB[source + 1]
                rgb[target + 2] = sourceRGB[source + 2]
            }
        }
        let profile = try loadBundledProfile("nuanyang400")
        let lut = try loadBundledLUT(profile.lutFile!)
        let spy = RenderSpy()
        let result = try FastDevelop.process(
            width: w, height: h, rgb8: rgb,
            originalData: Data(contentsOf: inputURL(0)),
            configuration: .init(profile: profile, lut: lut, ev: 0, seed: baselineSeed),
            renderer: spy)
        #expect(result.status == .full)
        #expect(spy.fullSizeCalls == 1)
    }
}
