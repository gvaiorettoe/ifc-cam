//
//  NegativeInversion.swift
//  IFC Cam
//
//  负片翻拍自动翻正（待办清单 D4：真实胶卷导入——负片翻拍自动翻正）。
//  引擎级实现，导入流接真时直接调用：
//  ① estimateBaseColor——直方图高百分位估计橙色片基（未曝光区 = 负片最亮处）；
//  ② invert——逐通道反相并以片基为黑场归一化（数学上等价 out = 1 − v/base），
//     再经 gamma 提升暗部（负片反差补偿）；
//  ③ looksLikeNegative——偏亮 + 橙色调启发式，导入时自动判定是否走翻正。
//
//  nonisolated 纯计算，与 Pipeline 同一纪律（Float32 [0,1]，可单测）。
//

import Foundation

nonisolated enum NegativeInversion {

    /// 片基色（橙色片基逐通道估计值）。
    struct BaseColor: Equatable, Sendable {
        let r: Float
        let g: Float
        let b: Float
    }

    // MARK: - ① 片基估计

    /// 512 桶直方图取每通道高百分位（默认 0.98）作为片基色。
    /// 负片的未曝光片基是全帧最亮区域，高百分位对划痕/灰尘比最大值稳健。
    static func estimateBaseColor(_ image: FloatImage, percentile: Float = 0.98) -> BaseColor {
        let clampedPercentile = min(max(percentile, 0.5), 1)
        var estimates: [Float] = []
        for channel in 0..<3 {
            var histogram = [Int](repeating: 0, count: 512)
            var count = 0
            var index = channel
            while index < image.pixels.count {
                let v = min(max(image.pixels[index], 0), 1)
                histogram[Int(v * 511)] += 1
                count += 1
                index += 3
            }
            let target = Int(Float(count) * clampedPercentile)
            var cumulative = 0
            var bucket = 511
            for i in 0..<512 {
                cumulative += histogram[i]
                if cumulative >= max(target, 1) {
                    bucket = i
                    break
                }
            }
            estimates.append(Float(bucket) / 511)
        }
        return BaseColor(r: estimates[0], g: estimates[1], b: estimates[2])
    }

    // MARK: - ② 翻正

    /// 负片 → 正片：
    /// 反相后以片基为黑场逐通道归一化——out = clip(1 − v / base)，
    /// 片基本身（v = base）恰好映到 0（黑场），全黑曝光区（v = 0）映到 1（白场）；
    /// 随后 pow(out, 1/gamma) 提升暗部（gamma > 1；gamma = 1 时不做反差补偿）。
    /// base 传 nil 时自动估计；base 通道为 0 的非法输入按 1 处理（不退化除零）。
    static func invert(_ image: FloatImage, base: BaseColor? = nil, gamma: Float = 1.8) -> FloatImage {
        let b = base ?? estimateBaseColor(image)
        let safeR = b.r > 1e-4 ? b.r : 1
        let safeG = b.g > 1e-4 ? b.g : 1
        let safeB = b.b > 1e-4 ? b.b : 1
        let invGamma = gamma > 1e-4 ? 1 / gamma : 1
        var out = image.pixels
        for i in stride(from: 0, to: out.count, by: 3) {
            out[i] = normalized(out[i], base: safeR, invGamma: invGamma)
            out[i + 1] = normalized(out[i + 1], base: safeG, invGamma: invGamma)
            out[i + 2] = normalized(out[i + 2], base: safeB, invGamma: invGamma)
        }
        return FloatImage(width: image.width, height: image.height, pixels: out)
    }

    private static func normalized(_ v: Float, base: Float, invGamma: Float) -> Float {
        let linear = min(max(1 - v / base, 0), 1)
        guard invGamma != 1 else { return linear }
        return pow(linear, invGamma)
    }

    // MARK: - ③ 负片自动判定

    /// 疑似负片启发式：整体偏亮（未曝光片基占幅面）且明显橙色（R > G > B 拉开）。
    /// 用于导入翻拍件时自动选择翻正路径；误判可由用户在导入界面改选。
    static func looksLikeNegative(_ image: FloatImage) -> Bool {
        var sums: [Float] = [0, 0, 0]
        let pixelCount = image.pixels.count / 3
        guard pixelCount > 0 else { return false }
        for i in stride(from: 0, to: image.pixels.count, by: 3) {
            sums[0] += image.pixels[i]
            sums[1] += image.pixels[i + 1]
            sums[2] += image.pixels[i + 2]
        }
        let r = sums[0] / Float(pixelCount)
        let g = sums[1] / Float(pixelCount)
        let b = sums[2] / Float(pixelCount)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let orangeCast = r > g && g > b && r > b * 1.3
        return luminance > 0.4 && orangeCast
    }
}
