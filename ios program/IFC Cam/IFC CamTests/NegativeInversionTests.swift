//
//  NegativeInversionTests.swift
//  IFC CamTests
//
//  负片翻拍自动翻正（待办清单 D4）：
//  ① 合成负片精确还原——正片 p 经橙色片基负片模型 n = base·(1−p)，
//     gamma=1 翻正后逐像素回到 p（容差 1e-4）
//  ② 片基帧——全片基（未曝光）翻正后全黑；全黑（最大曝光）翻正后全白
//  ③ gamma——gamma>1 提升暗部（输出 ≥ 线性值）；gamma=1 不变
//  ④ 片基估计——高百分位对少量坏点稳健（1% 纯白噪点不拉动估计值）
//  ⑤ 自动判定——橙色偏亮负片判 true；正常照片与暗底照片判 false
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("负片翻正：片基估计与反相归一化")
struct NegativeInversionTests {

    /// 造一张已知正片（4×4 渐变），再按负片模型 n = base·(1−p) 生成负片。
    private func makePair() -> (positive: FloatImage, negative: FloatImage, base: NegativeInversion.BaseColor) {
        let width = 4, height = 4
        var positivePixels: [Float] = []
        var negativePixels: [Float] = []
        let base = NegativeInversion.BaseColor(r: 0.85, g: 0.55, b: 0.30)   // 典型橙色片基
        for y in 0..<height {
            for x in 0..<width {
                let t = Float(y * width + x) / Float(width * height - 1)
                let p: [Float] = [t, 1 - t, 0.25 + 0.5 * t]
                let b: [Float] = [base.r, base.g, base.b]
                for c in 0..<3 {
                    positivePixels.append(p[c])
                    negativePixels.append(b[c] * (1 - p[c]))
                }
            }
        }
        return (FloatImage(width: width, height: height, pixels: positivePixels),
                FloatImage(width: width, height: height, pixels: negativePixels),
                base)
    }

    @Test("合成负片：gamma=1 翻正后逐像素回到正片")
    func exactRecovery() {
        let (positive, negative, base) = makePair()
        let inverted = NegativeInversion.invert(negative, base: base, gamma: 1)
        #expect(inverted.width == positive.width)
        for i in 0..<positive.pixels.count {
            #expect(abs(inverted.pixels[i] - positive.pixels[i]) < 1e-4)
        }
    }

    @Test("片基帧翻正全黑；全黑帧翻正全白")
    func baseAndBlackFrames() {
        let base = NegativeInversion.BaseColor(r: 0.85, g: 0.55, b: 0.30)
        var basePixels: [Float] = []
        var blackPixels: [Float] = []
        for _ in 0..<16 {
            basePixels.append(contentsOf: [base.r, base.g, base.b])
            blackPixels.append(contentsOf: [0, 0, 0])
        }
        let baseFrame = NegativeInversion.invert(
            FloatImage(width: 4, height: 4, pixels: basePixels), base: base, gamma: 1)
        #expect(baseFrame.pixels.allSatisfy { abs($0) < 1e-4 })

        let blackFrame = NegativeInversion.invert(
            FloatImage(width: 4, height: 4, pixels: blackPixels), base: base, gamma: 1)
        #expect(blackFrame.pixels.allSatisfy { abs($0 - 1) < 1e-4 })
    }

    @Test("gamma：>1 提升暗部；=1 线性不变")
    func gammaLift() {
        let base = NegativeInversion.BaseColor(r: 1, g: 1, b: 1)
        // 单像素 v = 0.75 → 线性 out = 0.25
        let image = FloatImage(width: 1, height: 1, pixels: [0.75, 0.75, 0.75])
        let linear = NegativeInversion.invert(image, base: base, gamma: 1)
        #expect(abs(linear.pixels[0] - 0.25) < 1e-4)
        let lifted = NegativeInversion.invert(image, base: base, gamma: 2)
        #expect(lifted.pixels[0] > linear.pixels[0])
        #expect(abs(lifted.pixels[0] - 0.5) < 1e-3)   // 0.25^(1/2) = 0.5
    }

    @Test("片基估计：高百分位对 1% 纯白噪点稳健")
    func baseEstimationRobust() {
        // 100×100 帧：99% 像素为片基色，1% 纯白噪点（划痕/灰尘最坏情况）
        var pixels: [Float] = []
        let total = 100 * 100
        for i in 0..<total {
            if i % 100 == 0 {
                pixels.append(contentsOf: [1, 1, 1])              // 1% 噪点
            } else {
                pixels.append(contentsOf: [0.85, 0.55, 0.30])     // 片基
            }
        }
        let base = NegativeInversion.estimateBaseColor(
            FloatImage(width: 100, height: 100, pixels: pixels), percentile: 0.98)
        #expect(abs(base.r - 0.85) < 0.01)
        #expect(abs(base.g - 0.55) < 0.01)
        #expect(abs(base.b - 0.30) < 0.01)
    }

    @Test("自动判定：橙色偏亮负片 true；正常照片与暗底照片 false")
    func negativeDetection() {
        // 橙色偏亮（负片）
        var negativePixels: [Float] = []
        for _ in 0..<64 { negativePixels.append(contentsOf: [0.80, 0.52, 0.28]) }
        #expect(NegativeInversion.looksLikeNegative(
            FloatImage(width: 8, height: 8, pixels: negativePixels)))

        // 正常照片：亮度中位、通道均衡
        var balancedPixels: [Float] = []
        for i in 0..<64 {
            let t = Float(i % 8) / 7
            balancedPixels.append(contentsOf: [t, t * 0.95, t * 0.9])
        }
        #expect(!NegativeInversion.looksLikeNegative(
            FloatImage(width: 8, height: 8, pixels: balancedPixels)))

        // 暗底橙色（不是未曝光片基占主导）
        var darkPixels: [Float] = []
        for _ in 0..<64 { darkPixels.append(contentsOf: [0.30, 0.20, 0.12]) }
        #expect(!NegativeInversion.looksLikeNegative(
            FloatImage(width: 8, height: 8, pixels: darkPixels)))
    }
}
