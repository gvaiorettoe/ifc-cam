//
//  PipelineParityTests.swift
//  IFC CamTests
//
//  计划 F2 Step 2：与 Web 基准逐图对齐（关颗粒中间层）+ EV 语义 + moji400 灰度机制
//  + Metal LUT 采样 vs CPU 采样一致性。
//
//  容差（交接文档/iOS前置交接清单.md「F2 管线契约」）：
//  iOS 输出 vs Web 基准 mean |Δ| ≤ 2/255（uint8 平均绝对差 ≤ 2.0）、
//  无系统性偏色（分通道均值差 < 0.5/255 即 uint8 单位 0.5）。
//  实际差异应远小于容差；若接近容差须查明原因而不是放宽。
//

import Foundation
import Metal
import Testing
@testable import IFC_Cam

@Suite("F2 管线一致性")
struct PipelineParityTests {

    // MARK: 前置：输入解码与资源完整性

    @Test("基准输入 PNG 解码锚点值正确（uint8 直通，无颜色管理漂移）")
    func inputDecodingAnchors() throws {
        let (w, h, rgb) = try loadPNGRGB8(
            referenceDir.appendingPathComponent("inputs/00_gradient.png"))
        #expect(w == 128 && h == 128)
        // 生成器：ramp=[u,v,(u+v)/2]，u=x/127，v=y/127；量化 (x*255) 截断
        #expect(Array(rgb[0..<3]) == [0, 0, 0])                    // (0,0)
        #expect(Array(rgb[(127 * 128 + 127) * 3..<(127 * 128 + 127) * 3 + 3]) == [255, 255, 255])
        #expect(Array(rgb[(0 * 128 + 127) * 3..<(0 * 128 + 127) * 3 + 3]) == [255, 0, 127])
        #expect(Array(rgb[(127 * 128 + 0) * 3..<(127 * 128 + 0) * 3 + 3]) == [0, 255, 127])
    }

    @Test("工程内配方/LUT 资源与基准 manifest 哈希一致（原样拷贝）")
    func resourceHashesMatchManifest() throws {
        let expected: [String: String] = [
            "nuanyang400.yaml": "a4515cd767312edc36c6257910b70182728cc3b0bb680a55104c8d2bc64abfa4",
            "qingri100.yaml": "b7d2b6a4ccf7bd88d5fc23cdd83ae6a7ed8406a3cb2cae0e79d25891d82e2762",
            "moji400.yaml": "608560499a8f57f7375cf81370e7a27a431266c1912e7bb4a783375b22530930",
            "nuanyang400.cube": "b04667e739e2c2170673088be3c9519b7fb48099b0632f94c3aba0e0b6da08e6",
            "qingri100.cube": "8d2ca3af7b292895b8c54717574dae5d2d6833afe10b828ad05c926adeb16cef",
            "moji400.cube": "abc7c0a34b318c1c18f990518bbaa4a086bd68e2bd33321ed478d1eaa2291e00",
        ]
        for (file, hash) in expected {
            let actual = try sha256Hex(of: bundledFilmsDir.appendingPathComponent(file))
            #expect(actual == hash, "\(file) 哈希不符：\(actual)")
        }
    }

    // MARK: 恒等管线

    @Test("恒等曲线 + 恒等 LUT + 关颗粒 → 恒等输出")
    func identityPipelinePassthrough() throws {
        let img = try loadBaselineInput(0)
        var profile = try loadBundledProfile("nuanyang400")
        profile.curve = [SIMD2(0, 0), SIMD2(1, 1)]
        profile.grainStrength = 0
        let lut = LUT3D(size: 2, data: [
            0, 0, 0, 1, 0, 0,
            0, 1, 0, 1, 1, 0,
            0, 0, 1, 1, 0, 1,
            0, 1, 1, 1, 1, 1,
        ])
        let result = Pipeline.process(
            img, configuration: .init(profile: profile, lut: lut, ev: 0, seed: baselineSeed))
        #expect(result.status == .full)
        var maxDiff = Float(0)
        for i in 0..<img.pixels.count {
            maxDiff = max(maxDiff, abs(result.image.pixels[i] - img.pixels[i]))
        }
        #expect(maxDiff <= 1e-6, "恒等管线最大偏差 \(maxDiff)")
    }

    // MARK: 与 Web 基准对齐（3 款 × 10 输入，关颗粒）

    @Test("Web 基准对齐：mean |Δ| ≤ 2/255、分通道均值差 < 0.5/255", arguments: filmIDs)
    func webParity(film: String) throws {
        let profile = try loadBundledProfile(film, grainDisabled: true)
        let lut = try loadBundledLUT(profile.lutFile!)
        let config = Pipeline.Configuration(profile: profile, lut: lut, ev: 0, seed: baselineSeed)

        var worstMeanAbs = 0.0
        var worstCase = ""
        var worstMaxAbs = 0
        var worstChannelShift = 0.0
        for i in 0..<baselineCases.count {
            let input = try loadBaselineInput(i)
            let result = Pipeline.process(input, configuration: config)
            let reference = try loadNograinReference(film: film, index: i)
            #expect(result.status == .full,
                    "\(film)/\(baselineCases[i]) 状态 \(result.status)：\(result.qcReasons)")
            #expect(result.qcReasons.isEmpty,
                    "\(film)/\(baselineCases[i]) 出现 QC 警告：\(result.qcReasons)")

            let out = result.image.quantizedRGB8()
            let stats = compareRGB8(out, reference.rgb)
            #expect(stats.meanAbsDiff <= 2.0,
                    "\(film)/\(baselineCases[i]) mean |Δ| \(stats.meanAbsDiff) 超容差 2.0（uint8）")
            for c in 0..<3 {
                #expect(abs(stats.perChannelMeanDiff[c]) < 0.5,
                        "\(film)/\(baselineCases[i]) 通道 \(c) 均值差 \(stats.perChannelMeanDiff[c]) 超容差 0.5（uint8）")
            }
            if stats.meanAbsDiff > worstMeanAbs {
                worstMeanAbs = stats.meanAbsDiff
                worstCase = baselineCases[i]
            }
            worstMaxAbs = max(worstMaxAbs, stats.maxAbsDiff)
            worstChannelShift = max(worstChannelShift, stats.perChannelMeanDiff.map(abs).max()!)
        }
        let summary = "[F2 parity] \(film): 最差 mean |Δ| = \(worstMeanAbs)（\(worstCase)），"
            + "最大单像素 |Δ| = \(worstMaxAbs)，最大分通道均值差 = \(worstChannelShift)（均 uint8 单位）"
        print(summary)
        Attachment.record(summary, named: "parity-\(film).txt")
    }

    // MARK: moji400 灰度

    @Test("灰度 LUT 机制：合成与真实黑白 LUT 均保持 R=G=B")
    func mojiGrayscaleMechanism() throws {
        // 合成灰度 LUT：每个节点 (r,g,b) → (v,v,v)，v 为节点坐标均值。
        // 三线性插值三通道算术完全一致 → 输出 R=G=B 位级相等。
        let n = 17
        var data = [Float](repeating: 0, count: n * n * n * 3)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let v = (Float(r) + Float(g) + Float(b)) / 3.0 / Float(n - 1)
                    let base = ((b * n + g) * n + r) * 3
                    data[base] = v
                    data[base + 1] = v
                    data[base + 2] = v
                }
            }
        }
        let grayLUT = LUT3D(size: n, data: data)
        let img = try loadBaselineInput(0)
        let out = Pipeline.applyLUT(img, lut: grayLUT)
        for p in 0..<(img.width * img.height) {
            let base = p * 3
            #expect(out.pixels[base] == out.pixels[base + 1]
                    && out.pixels[base + 1] == out.pixels[base + 2],
                    "像素 \(p) 通道不等：\(out.pixels[base...base + 2])")
        }

        // 真实黑白 LUT：渐变输入的每个像素也应保持 R=G=B，不再接受恒等占位表。
        let real = try loadBundledLUT("moji400.cube")
        let grayRamp = FloatImage(width: 4, height: 4,
                                  pixels: (0..<48).map { Float($0) / 47.0 })
        let realOutput = Pipeline.applyLUT(grayRamp, lut: real)
        for p in 0..<(grayRamp.width * grayRamp.height) {
            let base = p * 3
            #expect(abs(realOutput.pixels[base] - realOutput.pixels[base + 1]) < 1e-6
                    && abs(realOutput.pixels[base + 1] - realOutput.pixels[base + 2]) < 1e-6,
                    "真实黑白 LUT 像素 \(p) 通道不等：\(realOutput.pixels[base...base + 2])")
        }
    }

    // MARK: EV 语义（exposure.py apply_ev）

    @Test("EV 采样点：0.5+1EV≈0.6858；0.1−1EV≈0.0611；0.9+3EV 不提前截断")
    func evSamplePoints() {
        func constant(_ v: Float) -> FloatImage { FloatImage(width: 4, height: 4, repeating: v) }

        let plus1 = Pipeline.applyEV(constant(0.5), ev: 1.0)
        #expect(abs(plus1.pixels[0] - 0.6858361) < 1e-3, "0.5+1EV = \(plus1.pixels[0])")

        let minus1 = Pipeline.applyEV(constant(0.1), ev: -1.0)
        #expect(abs(minus1.pixels[0] - 0.0611188) < 1e-3, "0.1−1EV = \(minus1.pixels[0])")

        let plus3 = Pipeline.applyEV(constant(0.9), ev: 3.0)
        #expect(plus3.pixels[0] > 0.9, "0.9+3EV 被提前压暗：\(plus3.pixels[0])")
        #expect(plus3.pixels[0] != 1.0, "0.9+3EV 被提前截断到 1.0")
        #expect(abs(plus3.pixels[0] - 2.2163856) < 1e-3, "0.9+3EV = \(plus3.pixels[0])")

        // ev == 0 直通（与 Python apply_ev 的早退分支一致）
        let passthrough = Pipeline.applyEV(constant(0.37), ev: 0.0)
        #expect(passthrough == constant(0.37))
    }

    @Test("管线内 EV 与 ev_bias 相加：0.5+1EV 经完整管线输出 ≈0.6858")
    func evThroughPipeline() throws {
        var profile = try loadBundledProfile("nuanyang400")
        profile.curve = [SIMD2(0, 0), SIMD2(1, 1)]
        profile.grainStrength = 0
        profile.evBias = 0
        let result = Pipeline.process(
            FloatImage(width: 8, height: 8, repeating: 0.5),
            configuration: .init(profile: profile, lut: nil, ev: 1.0, seed: baselineSeed))
        #expect(result.status == .full)
        #expect(abs(result.image.pixels[0] - 0.6858361) < 1e-3,
                "管线输出 \(result.image.pixels[0])")
    }

    // MARK: Metal LUT 采样 vs CPU 采样

    @Test("Metal 采样与 CPU 采样浮点容差一致（恒等 LUT + 非恒等 LUT + 预览路径同配置）")
    func metalMatchesCPU() throws {
        let device = try #require(
            MTLCreateSystemDefaultDevice(),
            "Metal 不可用：须在验证记录与真机清单登记，不允许静默跳过")
        let sampler = try MetalLUTSampler(device: device)
        let img = try loadBaselineInput(0)

        // 非恒等 LUT（节点平方映射）确保三线性路径被真实采样
        let n = 17
        var data = [Float](repeating: 0, count: n * n * n * 3)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let base = ((b * n + g) * n + r) * 3
                    let rv = Float(r) / Float(n - 1), gv = Float(g) / Float(n - 1), bv = Float(b) / Float(n - 1)
                    data[base] = rv * rv
                    data[base + 1] = gv
                    data[base + 2] = min(1, bv * 1.2)
                }
            }
        }
        let luts = [
            try LUTParser.parse(LUTParser.identityCubeText(size: 2)),
            try loadBundledLUT("nuanyang400.cube"),
            LUT3D(size: n, data: data),
        ]
        var lutDiffs: [(max: Float, mean: Double)] = []
        for (index, lut) in luts.enumerated() {
            let cpu = Pipeline.applyLUT(img, lut: lut)
            let gpu = try sampler.sample(img, lut: lut)
            var maxDiff = Float(0)
            var sumDiff = 0.0
            for i in 0..<cpu.pixels.count {
                let d = abs(cpu.pixels[i] - gpu.pixels[i])
                maxDiff = max(maxDiff, d)
                sumDiff += Double(d)
            }
            let meanDiff = sumDiff / Double(cpu.pixels.count)
            #expect(maxDiff <= 1e-6, "LUT \(index) Metal/CPU 最大偏差 \(maxDiff)")
            #expect(meanDiff <= 1e-7, "LUT \(index) Metal/CPU 平均偏差 \(meanDiff)")
            lutDiffs.append((maxDiff, meanDiff))
        }

        // 预览路径与成片共用同一份 Configuration（接口级证明：同一个值传入两条路径）
        let profile = try loadBundledProfile("nuanyang400", grainDisabled: true)
        let config = Pipeline.Configuration(profile: profile, lut: luts[0], ev: 0, seed: baselineSeed)
        let film = Pipeline.baseGrade(img, configuration: config)
        let preview = try Pipeline.previewGrade(img, configuration: config, sampler: sampler)
        var maxDiff = Float(0)
        for i in 0..<film.pixels.count {
            maxDiff = max(maxDiff, abs(film.pixels[i] - preview.pixels[i]))
        }
        #expect(maxDiff <= 1e-6, "预览/成片同配置最大偏差 \(maxDiff)")
        let summary = "[F2 Metal] 恒等 LUT max |Δ| = \(lutDiffs[0].max), mean |Δ| = \(lutDiffs[0].mean)；"
            + "非恒等 LUT max |Δ| = \(lutDiffs[1].max), mean |Δ| = \(lutDiffs[1].mean)；"
            + "预览路径 vs 成片路径（同一份 Configuration）max |Δ| = \(maxDiff)"
        print(summary)
        Attachment.record(summary, named: "metal-vs-cpu.txt")
    }
}
