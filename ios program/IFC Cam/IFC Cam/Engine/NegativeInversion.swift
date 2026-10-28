//
//  NegativeInversion.swift
//  IFC Cam
//
//  负片手动翻正的纯图像算法（2026-10-28 起不再提供自动识别入口）：
//  ① estimateBaseColor——直方图高百分位估计橙色片基（未曝光区 = 负片最亮处）；
//  ② invert——逐通道反相并以片基为黑场归一化，再经 gamma 提升暗部。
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
}
