//
//  GrainAndFallbackTests.swift
//  FilmProtoTests
//
//  计划 F2：颗粒（确定性/统计量级/暗部加权）、光晕属性、QC 分类、分级回退链。
//
//  颗粒与 Web 的随机序列不同源（numpy PCG64 + PIL 定点 resize 无法跨平台逐像素复现，
//  基准 manifest 已声明），故对齐在关颗粒中间层做，颗粒统计量级与 Python 实测值对照：
//  （2026-10-20 用 app/film_engine 实测，输入 00_gradient.png，种子 20261019）
//    nuanyang400（0.04/3）mean|Δ| = 0.003399；moji400（0.08/4）= 0.007119；qingri100（0.02/2）= 0.001558
//
//  均值偏移说明：Python 的 min-max 归一化对极值统计敏感——Swift 侧 SplitMix64(20261019)
//  在第 360 对抽出一个 −4.8σ 合法样本，把 min 拉到 −4.80（max 仅 +3.28），归一化后噪声
//  均值 ≈ +0.18；numpy 同一种子无此离群值，噪声均值 ≈ −0.045。两侧偏移都是「种子抽签」
//  属性而非系统性偏色：物理上有意义的断言是 |shift| ≤ 0.25×strength（系统性偏移不超过
//  颗粒自身幅度的 1/4），Python 实测 ≤0.045×、Swift 实测 ≤0.094×，均远低于界限。
//

import Foundation
import Testing
@testable import FilmProto

@Suite("F2 颗粒 / 光晕 / QC / 回退")
struct GrainAndFallbackTests {

    private func gradientImage(_ size: Int = 128) -> FloatImage {
        var pixels = [Float](repeating: 0, count: size * size * 3)
        for y in 0..<size {
            for x in 0..<size {
                let base = (y * size + x) * 3
                pixels[base] = Float(x) / Float(size - 1)
                pixels[base + 1] = Float(y) / Float(size - 1)
                pixels[base + 2] = Float(x + y) / Float(2 * (size - 1))
            }
        }
        return FloatImage(width: size, height: size, pixels: pixels)
    }

    // MARK: 颗粒

    @Test("同种子同输出（确定性），不同种子不同输出，强度 0 输出不变")
    func grainDeterminism() throws {
        let img = gradientImage(64)
        let a = Pipeline.addGrain(img, strength: 0.08, cellSize: 4, seed: baselineSeed)
        let b = Pipeline.addGrain(img, strength: 0.08, cellSize: 4, seed: baselineSeed)
        #expect(a == b, "同种子应产生逐位相同输出")

        let c = Pipeline.addGrain(img, strength: 0.08, cellSize: 4, seed: baselineSeed &+ 1)
        #expect(a != c, "不同种子应产生不同输出")

        let zero = Pipeline.addGrain(img, strength: 0, cellSize: 4, seed: baselineSeed)
        #expect(zero == img, "强度 0 应原样返回")
    }

    /// Python 实测统计量级（见文件头注释），Swift 允许 ±50%～2× 的结构带宽。
    static let grainStatsReference: [(film: String, pythonMeanAbs: Double)] = [
        ("nuanyang400", 0.003399),
        ("moji400", 0.007119),
        ("qingri100", 0.001558),
    ]

    @Test("开颗粒统计量级与 Python 一致、均值偏移有界", arguments: grainStatsReference)
    func grainStatistics(film: String, pythonMeanAbs: Double) throws {
        let input = try loadBaselineInput(0)
        let grainProfile = try loadBundledProfile(film)
        let nograinProfile = try loadBundledProfile(film, grainDisabled: true)
        let lut = try loadBundledLUT(grainProfile.lutFile!)

        let grained = Pipeline.process(
            input, configuration: .init(profile: grainProfile, lut: lut, ev: 0, seed: baselineSeed))
        let plain = Pipeline.process(
            input, configuration: .init(profile: nograinProfile, lut: lut, ev: 0, seed: baselineSeed))
        #expect(grained.status == .full && plain.status == .full)

        var sumAbs = 0.0
        var sumSigned = 0.0
        for i in 0..<input.pixels.count {
            let d = Double(grained.image.pixels[i] - plain.image.pixels[i])
            sumAbs += abs(d)
            sumSigned += d
        }
        let meanAbs = sumAbs / Double(input.pixels.count)
        let meanShift = abs(sumSigned) / Double(input.pixels.count)
        #expect(meanAbs >= pythonMeanAbs * 0.5 && meanAbs <= pythonMeanAbs * 2.0,
                "\(film) mean|Δ| \(meanAbs) 不在 Python 实测 \(pythonMeanAbs) 的 [0.5×, 2×] 带宽内")
        #expect(meanShift <= Double(grainProfile.grainStrength) * 0.25,
                "\(film) 均值偏移 \(meanShift) 超过 0.25×strength（系统性偏移不得超过颗粒自身幅度的 1/4）")
        let summary = "[F2 grain] \(film): mean|Δ| = \(meanAbs)（Python \(pythonMeanAbs)），"
            + "|shift| = \(meanShift)（\(meanShift / Double(grainProfile.grainStrength))×strength）"
        print(summary)
        Attachment.record(summary, named: "grain-\(film).txt")
    }

    @Test("暗部加权：暗区平均绝对调整量大于亮区")
    func grainDarkWeighting() throws {
        let input = try loadBaselineInput(0)   // 渐变图，亮度覆盖 0…1
        let profile = try loadBundledProfile("moji400")   // 0.08/4，颗粒最重
        let lut = try loadBundledLUT(profile.lutFile!)
        let plain = Pipeline.process(
            input,
            configuration: .init(profile: try loadBundledProfile("moji400", grainDisabled: true),
                                 lut: lut, ev: 0, seed: baselineSeed))
        let grained = Pipeline.process(
            input, configuration: .init(profile: profile, lut: lut, ev: 0, seed: baselineSeed))

        var darkSum = 0.0, darkCount = 0
        var brightSum = 0.0, brightCount = 0
        for p in 0..<(input.width * input.height) {
            let base = p * 3
            let lum = (Double(plain.image.pixels[base]) + Double(plain.image.pixels[base + 1])
                       + Double(plain.image.pixels[base + 2])) / 3
            let d = abs(Double(grained.image.pixels[base] - plain.image.pixels[base]))
            if lum < 0.33 { darkSum += d; darkCount += 1 }
            if lum > 0.66 { brightSum += d; brightCount += 1 }
        }
        let darkMean = darkSum / Double(darkCount)
        let brightMean = brightSum / Double(brightCount)
        #expect(darkMean > brightMean, "暗区 \(darkMean) 应大于亮区 \(brightMean)")
        let summary = "[F2 grain] 暗区 mean|Δ| = \(darkMean)，亮区 = \(brightMean)，比值 = \(darkMean / brightMean)"
        print(summary)
        Attachment.record(summary, named: "grain-dark-weighting.txt")
    }

    // MARK: 光晕（当前三款 halation_enabled 全 false，验证实现属性）

    @Test("三款首发配方 halation_enabled 均为 false")
    func halationDisabledInProfiles() throws {
        for film in filmIDs {
            #expect(try loadBundledProfile(film).halationEnabled == false, "\(film) 应关闭光晕")
        }
    }

    @Test("光晕属性：强度 0 原样返回；正强度只增不减、作用于高光、整体不越界")
    func halationProperties() {
        let size = 32
        var pixels = [Float](repeating: 0.2, count: size * size * 3)
        // 中央高光块
        for y in 12..<20 {
            for x in 12..<20 {
                let base = (y * size + x) * 3
                pixels[base] = 0.95
                pixels[base + 1] = 0.93
                pixels[base + 2] = 0.9
            }
        }
        let img = FloatImage(width: size, height: size, pixels: pixels)

        let zero = Pipeline.addHalation(img, strength: 0, radius: 4, tint: SIMD3(1.0, 0.4, 0.25))
        #expect(zero == img, "强度 0 应原样返回")

        let out = Pipeline.addHalation(img, strength: 0.6, radius: 4, tint: SIMD3(1.0, 0.4, 0.25))
        var increased = 0
        for i in 0..<pixels.count {
            #expect(out.pixels[i] >= img.pixels[i] - 1e-6, "光晕不应压暗像素")
            #expect(out.pixels[i] <= 1.0, "光晕输出应 clip 到 [0,1]")
            if out.pixels[i] > img.pixels[i] + 1e-3 { increased += 1 }
        }
        #expect(increased > 0, "高光区应有增益")
    }

    // MARK: QC 分类（qc.py）

    @Test("非有限值失败；压平失败；亮度漂移/死白死黑只警告")
    func qcClassification() {
        let gradient = gradientImage()

        var nanImage = gradient
        nanImage.pixels[100] = .nan
        let r1 = Pipeline.qcCheck(original: gradient, rendered: nanImage)
        #expect(!r1.passed)
        #expect(r1.reasons.contains { $0.contains("非有限数值") })

        let flat = FloatImage(width: 128, height: 128, repeating: 0.5)
        let r2 = Pipeline.qcCheck(original: gradient, rendered: flat)
        #expect(!r2.passed)
        #expect(r2.reasons.contains { $0.contains("输出异常平坦") })

        let dark = FloatImage(width: 128, height: 128, repeating: 0.3)
        let bright = FloatImage(width: 128, height: 128, repeating: 0.7)
        let r3 = Pipeline.qcCheck(original: dark, rendered: bright)
        #expect(r3.passed, "亮度漂移只应警告")
        #expect(r3.warnings.contains { $0.contains("平均亮度漂移") })

        let mid = FloatImage(width: 128, height: 128, repeating: 0.5)
        let clippedOut = FloatImage(width: 128, height: 128, repeating: 0.99)
        let r4 = Pipeline.qcCheck(original: mid, rendered: clippedOut)
        #expect(r4.passed, "死白死黑增量只应警告")
        #expect(r4.warnings.contains { $0.contains("死白死黑") })
    }

    // MARK: 分级回退（pipeline.py process）

    @Test("退化曲线压平输出：full → no_texture 均失败 → safe_profile 保留原图色彩")
    func fallbackToSafeProfile() throws {
        var profile = try loadBundledProfile("nuanyang400", grainDisabled: true)
        profile.curve = [SIMD2(0, 0.5), SIMD2(1, 0.5)]   // 输出被压平为常数
        let lut = try loadBundledLUT(profile.lutFile!)
        let input = gradientImage()
        let result = Pipeline.process(
            input, configuration: .init(profile: profile, lut: lut, ev: 0, seed: baselineSeed))
        #expect(result.status == .safeProfile)
        #expect(result.qcReasons.count >= 2, "两级失败原因都应保留：\(result.qcReasons)")
        #expect(result.qcReasons.allSatisfy { $0.contains("输出异常平坦") })
        // 安全配方 = 恒等曲线 + 恒等占位 LUT → 输出 ≈ 原图
        var maxDiff = Float(0)
        for i in 0..<input.pixels.count {
            maxDiff = max(maxDiff, abs(result.image.pixels[i] - input.pixels[i]))
        }
        #expect(maxDiff <= 1e-6, "safe_profile 输出应≈原图，最大偏差 \(maxDiff)")
    }

    @Test("安全配方也失败（恒值 LUT）：unprocessed 逐位保留原图")
    func fallbackToUnprocessed() throws {
        var profile = try loadBundledProfile("nuanyang400", grainDisabled: true)
        profile.curve = [SIMD2(0, 0.5), SIMD2(1, 0.5)]
        let constantLUT = LUT3D(size: 2, data: [Float](repeating: 0.5, count: 2 * 2 * 2 * 3))
        let input = gradientImage()
        let result = Pipeline.process(
            input, configuration: .init(profile: profile, lut: constantLUT, ev: 0, seed: baselineSeed))
        #expect(result.status == .unprocessed)
        #expect(result.image == input, "unprocessed 必须逐位保留原图")
        #expect(result.qcReasons.count >= 3, "三级失败原因都应保留：\(result.qcReasons)")
    }

    @Test("质感层失败（光晕产生非有限值）：full 失败 → no_texture 通过")
    func fallbackToNoTexture() throws {
        var profile = try loadBundledProfile("nuanyang400", grainDisabled: true)
        profile.curve = [SIMD2(0, 0), SIMD2(1, 1)]
        profile.halationEnabled = true
        profile.halationStrength = 1
        profile.halationRadius = 2
        profile.halationTint = SIMD3(.nan, .nan, .nan)   // 注入质感层故障
        let lut = try loadBundledLUT(profile.lutFile!)
        let input = gradientImage()
        let result = Pipeline.process(
            input, configuration: .init(profile: profile, lut: lut, ev: 0, seed: baselineSeed))
        #expect(result.status == .noTexture)
        #expect(result.qcReasons.contains { $0.contains("非有限数值") })
    }
}
