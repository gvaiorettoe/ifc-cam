//
//  Pipeline.swift
//  IFC Cam
//
//  调色管线 CPU 参考实现（Float32），与 app/film_engine/ 逐节对应：
//  sRGB 输入 [0,1] → EV（线性光乘 2^ev 回 sRGB，不提前截断）→ 响应曲线（np.interp 语义，
//  端点外夹取，输出 clip [0,1]）→ 3D LUT 三线性（索引 [b,g,r]，coords=clip*(n-1)，floor 夹到 n-2）
//  → 可选光晕 → QC（颗粒前执行）→ 颗粒（低分辨率正态噪声归一化→uint8→双线性放大→[-1,1]，
//  1-亮度加权）→ clip。失败分级回退：full → no_texture → safe_profile → unprocessed。
//  LUT 采样另提供 Metal compute shader 手写三线性作为预览路径，
//  与成片共用同一份 Pipeline.Configuration。
//
//  已记录的跨平台偏差（基准 manifest 亦说明）：
//  - 颗粒/光晕的随机序列与高斯模糊核与 numpy/PIL 不同源，无法逐像素复现，
//    对齐以关颗粒中间层为准，颗粒统计量单独验证；
//  - PIL resize/高斯模糊内部为定点/uint8 路径，本实现用 Double 浮点核，结构一致。
//

import Foundation
import Metal

// MARK: - 图像容器（Float32，RGB 交错，与 numpy (H, W, 3) 同构）

struct FloatImage: Equatable {
    let width: Int
    let height: Int
    /// RGB 交错：pixels[(y * width + x) * 3 + channel]
    var pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height * 3)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(width: Int, height: Int, repeating value: Float) {
        self.init(width: width, height: height,
                  pixels: [Float](repeating: value, count: width * height * 3))
    }

    /// uint8 RGB → Float32 /255（与 Python np.asarray(..., dtype=np.float32) / 255.0 一致）
    init(width: Int, height: Int, rgb8: [UInt8]) {
        precondition(rgb8.count == width * height * 3)
        self.width = width
        self.height = height
        self.pixels = rgb8.map { Float($0) / 255.0 }
    }

    /// 量化输出：clip [0,1] → ×255（Float32 算术）→ 截断 uint8（对应 (x*255).astype(np.uint8)）
    func quantizedRGB8() -> [UInt8] {
        pixels.map { v -> UInt8 in
            guard v.isFinite else { return 0 }
            let q = min(max(v, 0), 1) * 255
            return UInt8(min(max(q, 0), 255))
        }
    }
}

// MARK: - 结果类型

enum PipelineStatus: String, Equatable {
    case full
    case noTexture = "no_texture"
    case safeProfile = "safe_profile"
    case unprocessed
}

struct QCReport: Equatable {
    let passed: Bool
    let reasons: [String]     // 技术错误（导致失败）
    let warnings: [String]    // 风格观察（不失败）
}

struct ProcessResult: Equatable {
    let image: FloatImage
    let status: PipelineStatus
    let qcReasons: [String]
}

// MARK: - 管线

/// nonisolated：像素级 CPU/Metal 计算不得占用主 Actor（30fps 预览路径）。
nonisolated enum Pipeline {

    /// 预览与成片共用的同一份配置：EV（拍摄期已由硬件承载时为 0）、配方、LUT、颗粒种子。
    /// 任何一路改动都必须改这一个类型，从接口上杜绝「预览一套、成片一套」。
    struct Configuration: Equatable {
        var profile: FilmProfile
        var lut: LUT3D?
        var ev: Float
        var seed: UInt64
    }

    // MARK: EV（exposure.py）

    static func srgbToLinear(_ x: Float) -> Float {
        let c = max(x, 0)
        if c <= 0.04045 { return c / 12.92 }
        return powf((c + 0.055) / 1.055, 2.4)
    }

    static func linearToSrgb(_ x: Float) -> Float {
        let c = max(x, 0)
        if c <= 0.0031308 { return c * 12.92 }
        return 1.055 * powf(c, 1.0 / 2.4) - 0.055
    }

    /// 曝光补偿：线性光空间每 +1 EV 亮度乘 2。不提前截断，保留高光余量（>1.0）。
    static func applyEV(_ image: FloatImage, ev: Float) -> FloatImage {
        if ev == 0.0 { return image }
        let multiplier = Float(pow(2.0, Double(ev)))
        var out = image
        for i in out.pixels.indices {
            out.pixels[i] = linearToSrgb(srgbToLinear(image.pixels[i]) * multiplier)
        }
        return out
    }

    // MARK: 响应曲线（exposure.py apply_response_curve / np.interp 语义）

    /// 分段线性曲线，逐通道应用。np.interp 内部为 float64 运算；端点外夹取；输出 clip [0,1]。
    static func applyResponseCurve(_ image: FloatImage, points: [SIMD2<Float>]) -> FloatImage {
        precondition(points.count >= 2, "响应曲线至少需要 2 个控制点")
        let xs = points.map { Double($0.x) }
        let ys = points.map { Double($0.y) }
        let last = points.count - 1
        var out = image
        for i in out.pixels.indices {
            let x = Double(image.pixels[i])
            let y: Double
            if x <= xs[0] {
                y = ys[0]
            } else if x >= xs[last] {
                y = ys[last]
            } else {
                var j = 1
                while x > xs[j] { j += 1 }
                let slope = (ys[j] - ys[j - 1]) / (xs[j] - xs[j - 1])
                y = ys[j - 1] + slope * (x - xs[j - 1])
            }
            out.pixels[i] = min(max(Float(y), 0), 1)
        }
        return out
    }

    // MARK: 3D LUT 三线性（color.py apply_lut），Float32 逐步对齐

    static func applyLUT(_ image: FloatImage, lut: LUT3D) -> FloatImage {
        let n = lut.size
        let scale = Float(n - 1)
        var out = image
        for p in 0..<(image.width * image.height) {
            let base = p * 3
            let r = min(max(image.pixels[base], 0), 1) * scale
            let g = min(max(image.pixels[base + 1], 0), 1) * scale
            let b = min(max(image.pixels[base + 2], 0), 1) * scale
            let r0 = min(max(Int(floorf(r)), 0), n - 2)
            let g0 = min(max(Int(floorf(g)), 0), n - 2)
            let b0 = min(max(Int(floorf(b)), 0), n - 2)
            let dr = r - Float(r0)
            let dg = g - Float(g0)
            let db = b - Float(b0)
            for c in 0..<3 {
                let c000 = lut.value(b: b0, g: g0, r: r0, channel: c)
                let c001 = lut.value(b: b0, g: g0, r: r0 + 1, channel: c)
                let c010 = lut.value(b: b0, g: g0 + 1, r: r0, channel: c)
                let c011 = lut.value(b: b0, g: g0 + 1, r: r0 + 1, channel: c)
                let c100 = lut.value(b: b0 + 1, g: g0, r: r0, channel: c)
                let c101 = lut.value(b: b0 + 1, g: g0, r: r0 + 1, channel: c)
                let c110 = lut.value(b: b0 + 1, g: g0 + 1, r: r0, channel: c)
                let c111 = lut.value(b: b0 + 1, g: g0 + 1, r: r0 + 1, channel: c)
                let c00 = c000 * (1 - dr) + c001 * dr
                let c01 = c010 * (1 - dr) + c011 * dr
                let c10 = c100 * (1 - dr) + c101 * dr
                let c11 = c110 * (1 - dr) + c111 * dr
                let c0 = c00 * (1 - dg) + c01 * dg
                let c1 = c10 * (1 - dg) + c11 * dg
                out.pixels[base + c] = c0 * (1 - db) + c1 * db
            }
        }
        return out
    }

    // MARK: 光晕（texture.py add_halation）

    /// 光晕：高光区暖色辉光扩散。三款首发卷均关闭，仍需实现并测其属性。
    /// 注：Python 版经 uint8 + PIL GaussianBlur；本实现保持浮点、可分离高斯核（sigma = radius）。
    static func addHalation(_ image: FloatImage, strength: Float, radius: Float, tint: SIMD3<Float>) -> FloatImage {
        if strength <= 0 { return image }
        let count = image.width * image.height
        var mask = [Float](repeating: 0, count: count)
        var highlights = [Float](repeating: 0, count: count * 3)
        var maxHighlight = Float(0)
        for p in 0..<count {
            let base = p * 3
            let lum = (image.pixels[base] + image.pixels[base + 1] + image.pixels[base + 2]) / 3
            let m = min(max((lum - 0.85) / 0.15, 0), 1)
            mask[p] = m
            for c in 0..<3 {
                let v = image.pixels[base + c] * m
                highlights[base + c] = v
                if v > maxHighlight { maxHighlight = v }
            }
        }
        let glow: [Float]
        if maxHighlight > 0 {
            glow = gaussianBlur(highlights, width: image.width, height: image.height, sigma: radius)
        } else {
            glow = highlights
        }
        var out = image
        for i in out.pixels.indices {
            let c = i % 3
            let tintComponent: Float
            switch c {
            case 0: tintComponent = tint.x
            case 1: tintComponent = tint.y
            default: tintComponent = tint.z
            }
            let v = image.pixels[i] + glow[i] * tintComponent * strength
            out.pixels[i] = min(max(v, 0), 1)
        }
        return out
    }

    /// 可分离高斯模糊（边缘夹取），用于光晕。
    static func gaussianBlur(_ pixels: [Float], width: Int, height: Int, sigma: Float) -> [Float] {
        let s = Double(max(sigma, 0.01))
        let half = max(1, Int((3.0 * s).rounded(.up)))
        var kernel = [Double](repeating: 0, count: 2 * half + 1)
        var sum = 0.0
        for i in -half...half {
            let w = exp(-Double(i * i) / (2 * s * s))
            kernel[i + half] = w
            sum += w
        }
        for i in kernel.indices { kernel[i] /= sum }
        var tmp = [Double](repeating: 0, count: pixels.count)
        for y in 0..<height {
            for x in 0..<width {
                for c in 0..<3 {
                    var acc = 0.0
                    for k in -half...half {
                        let xx = min(max(x + k, 0), width - 1)
                        acc += Double(pixels[(y * width + xx) * 3 + c]) * kernel[k + half]
                    }
                    tmp[(y * width + x) * 3 + c] = acc
                }
            }
        }
        var out = [Float](repeating: 0, count: pixels.count)
        for y in 0..<height {
            for x in 0..<width {
                for c in 0..<3 {
                    var acc = 0.0
                    for k in -half...half {
                        let yy = min(max(y + k, 0), height - 1)
                        acc += tmp[(yy * width + x) * 3 + c] * kernel[k + half]
                    }
                    out[(y * width + x) * 3 + c] = Float(acc)
                }
            }
        }
        return out
    }

    // MARK: QC（qc.py）

    static let maxLumDrift = 0.25        // 警告阈值，不判失败
    static let maxClipIncrease = 0.35    // 裁切占比增量警告阈值，不判失败
    static let minFlatRange = 0.02       // 输出异常平坦的失败阈值
    static let minOriginalRange = 0.05   // 原图「有内容」的判定阈值

    /// numpy percentile（method='linear'）语义。
    static func percentile(_ sorted: [Float], _ q: Double) -> Double {
        let n = sorted.count
        precondition(n > 0)
        let pos = (Double(n) - 1) * q / 100.0
        let i = Int(pos)
        if i + 1 >= n { return Double(sorted[n - 1]) }
        let frac = pos - Double(i)
        return Double(sorted[i]) + frac * (Double(sorted[i + 1]) - Double(sorted[i]))
    }

    static func channelRange(_ image: FloatImage) -> Double {
        var result = Double.infinity
        let count = image.width * image.height
        for ch in 0..<3 {
            var values = [Float]()
            values.reserveCapacity(count)
            for p in 0..<count { values.append(image.pixels[p * 3 + ch]) }
            values.sort()
            let range = percentile(values, 99) - percentile(values, 1)
            result = min(result, range)
        }
        return result
    }

    static func mean(_ values: [Float]) -> Double {
        var sum = 0.0
        for v in values { sum += Double(v) }
        return sum / Double(values.count)
    }

    static func clipFraction(_ image: FloatImage) -> Double {
        var clipped = 0
        for v in image.pixels where v < 0.02 || v > 0.98 { clipped += 1 }
        return Double(clipped) / Double(image.pixels.count)
    }

    static func qcCheck(original: FloatImage, rendered: FloatImage) -> QCReport {
        var reasons: [String] = []
        var warnings: [String] = []
        if rendered.pixels.contains(where: { !$0.isFinite }) {
            reasons.append("渲染结果含非有限数值（nan/inf）")
        } else {
            let origRange = channelRange(original)
            let outRange = channelRange(rendered)
            if origRange >= minOriginalRange, outRange < minFlatRange {
                reasons.append(String(
                    format: "输出异常平坦（动态范围 %.3f < 0.02，原图 %.3f）", outRange, origRange))
            }
            let drift = abs(mean(rendered.pixels) - mean(original.pixels))
            if drift > maxLumDrift {
                warnings.append(String(
                    format: "平均亮度漂移 %.3f > 0.25（风格观察，不失败）", drift))
            }
            let clipInc = clipFraction(rendered) - clipFraction(original)
            if clipInc > maxClipIncrease {
                warnings.append(String(
                    format: "死白死黑占比增量 %.3f > 0.35（风格观察，不失败）", clipInc))
            }
        }
        return QCReport(passed: reasons.isEmpty, reasons: reasons, warnings: warnings)
    }

    // MARK: 颗粒（texture.py add_grain）

    /// 确定性 PRNG（SplitMix64）：同种子同输出，供对齐测试。
    struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func uniform() -> Double {
            Double(next() >> 11) * (1.0 / 9007199254740992.0)   // [0, 1)
        }

        /// Box-Muller 正态对，行优先消费（结构对应 numpy rng.normal 的 C 序填充）。
        mutating func normalPair() -> (Double, Double) {
            let u1 = max(uniform(), 1e-300)
            let u2 = uniform()
            let r = (-2.0 * log(u1)).squareRoot()
            return (r * cos(2.0 * .pi * u2), r * sin(2.0 * .pi * u2))
        }
    }

    /// PIL Image.resize BILINEAR 的系数（上采样 filterscale=1；截断边界与 C 实现一致）。
    static func bilinearCoefficients(inSize: Int, outSize: Int) -> [(offset: Int, weights: [Double])] {
        let scale = Double(inSize) / Double(outSize)
        let filterscale = max(scale, 1.0)
        let support = 1.0 * filterscale
        var result: [(Int, [Double])] = []
        result.reserveCapacity(outSize)
        for xx in 0..<outSize {
            let center = (Double(xx) + 0.5) * scale
            let xmin = max(0, Int(center - support))          // C 截断语义
            let xmax = min(inSize, Int(center + support))     // C 截断语义
            var weights: [Double] = []
            var sum = 0.0
            for x in xmin..<xmax {
                let t = (Double(x) + 0.5 - center) / filterscale
                let w = max(0.0, 1.0 - abs(t))
                weights.append(w)
                sum += w
            }
            if sum > 0 { for i in weights.indices { weights[i] /= sum } }
            result.append((xmin, weights))
        }
        return result
    }

    static func resizeBilinear(_ src: [Double], sw: Int, sh: Int, dw: Int, dh: Int) -> [Double] {
        let cx = bilinearCoefficients(inSize: sw, outSize: dw)
        let cy = bilinearCoefficients(inSize: sh, outSize: dh)
        var tmp = [Double](repeating: 0, count: sh * dw)
        for y in 0..<sh {
            for x in 0..<dw {
                let (off, ws) = cx[x]
                var acc = 0.0
                for (k, w) in ws.enumerated() { acc += src[y * sw + off + k] * w }
                tmp[y * dw + x] = acc
            }
        }
        var dst = [Double](repeating: 0, count: dh * dw)
        for y in 0..<dh {
            let (off, ws) = cy[y]
            for x in 0..<dw {
                var acc = 0.0
                for (k, w) in ws.enumerated() { acc += tmp[(off + k) * dw + x] * w }
                dst[y * dw + x] = acc
            }
        }
        return dst
    }

    /// 颗粒噪声格（[0,1]）：低分辨率正态噪声 → min-max 归一化 → uint8 量化节点 → /255。
    /// CPU 参考路径（addGrain）与 GPU 融合路径（MetalGradeRenderer）共用同一来源，
    /// 两条路径的颗粒逐像素同源（上采样系数亦共用 bilinearCoefficients）。
    static func grainNoiseGrid(width w: Int, height h: Int, cellSize: Int, seed: UInt64)
        -> (grid: [Float], gw: Int, gh: Int) {
        let cell = max(1, cellSize)
        let gh = h / cell + 1
        let gw = w / cell + 1
        var rng = SplitMix64(seed: seed)
        var small = [Float](repeating: 0, count: gh * gw)
        var i = 0
        while i < small.count {
            let (z0, z1) = rng.normalPair()
            small[i] = Float(z0)
            if i + 1 < small.count { small[i + 1] = Float(z1) }
            i += 2
        }
        var lo = Float.infinity
        var hi = -Float.infinity
        for v in small { lo = min(lo, v); hi = max(hi, v) }
        let span = (hi - lo) == 0 ? Float(1) : (hi - lo)
        // 归一化 → uint8（Python 中间经 PIL uint8 图像，此处保留同一量化节点）→ [0,1]
        var grid = [Float](repeating: 0, count: small.count)
        for j in small.indices {
            let v01 = (small[j] - lo) / span
            let byte = UInt8(min(max(v01 * 255, 0), 255))
            grid[j] = Float(byte) / 255.0
        }
        return (grid, gw, gh)
    }

    /// 程序颗粒：低分辨率噪声上采样成结块，阴影处更重。强度 ≤ 0 直接返回。
    static func addGrain(_ image: FloatImage, strength: Float, cellSize: Int, seed: UInt64) -> FloatImage {
        if strength <= 0 { return image }
        let w = image.width
        let h = image.height
        let noise = grainNoiseGrid(width: w, height: h, cellSize: cellSize, seed: seed)
        let upscaled = resizeBilinear(noise.grid.map { Double($0) }, sw: noise.gw, sh: noise.gh, dw: w, dh: h)
        var out = image
        for p in 0..<(w * h) {
            let base = p * 3
            let lum = (image.pixels[base] + image.pixels[base + 1] + image.pixels[base + 2]) / 3
            let weight = 1.0 - lum   // 阴影颗粒更明显
            let noise = Float(upscaled[p] * 2.0 - 1.0)
            for c in 0..<3 {
                let v = image.pixels[base + c] + noise * strength * weight
                out.pixels[base + c] = min(max(v, 0), 1)
            }
        }
        return out
    }

    // MARK: 完整管线（pipeline.py process + 分级回退）

    /// 基础调色：EV + 响应曲线 + LUT。
    static func baseGrade(_ image: FloatImage, configuration: Configuration) -> FloatImage {
        var x = applyEV(image, ev: configuration.ev + configuration.profile.evBias)
        x = applyResponseCurve(x, points: configuration.profile.curve)
        if let lut = configuration.lut {
            x = applyLUT(clipped(x), lut: lut)
        }
        return x
    }

    /// 安全配方：恒等曲线、无 EV 偏移、仅 LUT。不复用任何导致失败的参数。
    static func safeGrade(_ image: FloatImage, lut: LUT3D?) -> FloatImage {
        var x = image
        if let lut {
            x = applyLUT(x, lut: lut)
        }
        return clipped(x)
    }

    static func clipped(_ image: FloatImage) -> FloatImage {
        var out = image
        for i in out.pixels.indices {
            out.pixels[i] = min(max(image.pixels[i], 0), 1)
        }
        return out
    }

    /// 四层管线 + 分级回退。每级失败重跑下一级并重新质检；全部失败保留原图。
    /// QC 在颗粒前执行（随机颗粒会掩盖「输出被压平」的技术错误）。
    static func process(_ image: FloatImage, configuration: Configuration,
                        sampler: MetalLUTSampler? = nil) -> ProcessResult {
        let profile = configuration.profile
        var reasons: [String] = []

        // 相册显示可把同一份配置的 LUT 采样交给 Metal；GPU 不可用时仍走 CPU 参考路径。
        func gradeBase(_ input: FloatImage) -> FloatImage {
            if let sampler,
               let graded = try? previewGrade(input, configuration: configuration, sampler: sampler) {
                return graded
            }
            return baseGrade(input, configuration: configuration)
        }

        // 第一级：完整管线
        var x = gradeBase(image)
        if profile.halationEnabled {
            x = addHalation(x, strength: profile.halationStrength,
                            radius: profile.halationRadius, tint: profile.halationTint)
        }
        let r1 = qcCheck(original: image, rendered: x)
        if r1.passed {
            let out = clipped(addGrain(x, strength: profile.grainStrength,
                                       cellSize: profile.grainSize, seed: configuration.seed))
            return ProcessResult(image: out, status: .full, qcReasons: r1.warnings)
        }
        reasons.append(contentsOf: r1.reasons)

        // 第二级：去质感层（保留 EV/曲线/LUT）
        let out2 = clipped(gradeBase(image))
        let r2 = qcCheck(original: image, rendered: out2)
        if r2.passed {
            return ProcessResult(image: out2, status: .noTexture, qcReasons: reasons)
        }
        reasons.append(contentsOf: r2.reasons)

        // 第三级：安全配方（恒等曲线 + 无 EV 偏移 + 仅 LUT）
        let out3 = safeGrade(image, lut: configuration.lut)
        let r3 = qcCheck(original: image, rendered: out3)
        if r3.passed {
            return ProcessResult(image: out3, status: .safeProfile, qcReasons: reasons)
        }
        reasons.append(contentsOf: r3.reasons)

        // 最终：保留原图，明确标记未处理
        return ProcessResult(image: image, status: .unprocessed, qcReasons: reasons)
    }

    // MARK: 预览路径（Metal LUT 采样，同一份 Configuration）

    /// 实时预览调色：与成片 baseGrade 同一份 Configuration；EV/曲线在 CPU，
    /// LUT 采样走 Metal compute shader（手写三线性，不用 CIFilter 近似）。
    /// 30fps 全链 GPU 化与相机接入属计划 F2 Step 3，验证以真机为准。
    static func previewGrade(_ image: FloatImage, configuration: Configuration,
                             sampler: MetalLUTSampler) throws -> FloatImage {
        var x = applyEV(image, ev: configuration.ev + configuration.profile.evBias)
        x = applyResponseCurve(x, points: configuration.profile.curve)
        if let lut = configuration.lut {
            x = try sampler.sample(clipped(x), lut: lut)
        }
        return x
    }
}

// MARK: - Metal LUT 采样器（预览路径）

enum MetalLUTError: Error, Equatable {
    /// Metal 不可用（此设备/模拟器无 GPU 支持）
    case deviceUnavailable
    /// 着色器函数缺失：%@
    case functionMissing(String)
    /// GPU 命令执行失败
    case commandFailed

    var message: String {
        switch self {
        case .deviceUnavailable: return "Metal 不可用（此设备/模拟器无 GPU 支持）"
        case .functionMissing(let name): return "着色器函数缺失：\(name)"
        case .commandFailed: return "GPU 命令执行失败"
        }
    }
}

extension MetalLUTError: LocalizedError {
    var errorDescription: String? { message }
}

/// 用 Metal compute shader 手写三线性插值采样 3D LUT（不用 CIFilter 近似）。
/// 关 fast-math 编译，与 CPU Float32 参考实现对齐。nonisolated：GPU 提交不占主 Actor。
nonisolated final class MetalLUTSampler: @unchecked Sendable {

    /// 相册各尺寸重绘共用已编译的 compute pipeline，避免每张图重新编译 shader。
    static let shared = try? MetalLUTSampler()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    // lut 索引约定 [b, g, r]，R 最快；coords = clamp(c,0,1) * (n-1)，floor 后夹到 n-2
    kernel void lutTrilinear(device const float* input [[buffer(0)]],
                             device float* output [[buffer(1)]],
                             device const float* lut [[buffer(2)]],
                             constant int& lutSize [[buffer(3)]],
                             uint gid [[thread_position_in_grid]]) {
        const uint base = gid * 3u;
        const float scale = float(lutSize - 1);
        const float r = clamp(input[base], 0.0f, 1.0f) * scale;
        const float g = clamp(input[base + 1u], 0.0f, 1.0f) * scale;
        const float b = clamp(input[base + 2u], 0.0f, 1.0f) * scale;
        const int r0 = clamp(int(floor(r)), 0, lutSize - 2);
        const int g0 = clamp(int(floor(g)), 0, lutSize - 2);
        const int b0 = clamp(int(floor(b)), 0, lutSize - 2);
        const float dr = r - float(r0);
        const float dg = g - float(g0);
        const float db = b - float(b0);
        const int n = lutSize;
        #define LUT_AT(bb, gg, rr) (lut + 3u * (uint)((bb) * n * n + (gg) * n + (rr)))
        for (int c = 0; c < 3; c++) {
            const float c000 = LUT_AT(b0,     g0,     r0    )[c];
            const float c001 = LUT_AT(b0,     g0,     r0 + 1)[c];
            const float c010 = LUT_AT(b0,     g0 + 1, r0    )[c];
            const float c011 = LUT_AT(b0,     g0 + 1, r0 + 1)[c];
            const float c100 = LUT_AT(b0 + 1, g0,     r0    )[c];
            const float c101 = LUT_AT(b0 + 1, g0,     r0 + 1)[c];
            const float c110 = LUT_AT(b0 + 1, g0 + 1, r0    )[c];
            const float c111 = LUT_AT(b0 + 1, g0 + 1, r0 + 1)[c];
            const float c00 = c000 * (1.0f - dr) + c001 * dr;
            const float c01 = c010 * (1.0f - dr) + c011 * dr;
            const float c10 = c100 * (1.0f - dr) + c101 * dr;
            const float c11 = c110 * (1.0f - dr) + c111 * dr;
            const float c0 = c00 * (1.0f - dg) + c01 * dg;
            const float c1 = c10 * (1.0f - dg) + c11 * dg;
            output[base + uint(c)] = c0 * (1.0f - db) + c1 * db;
        }
        #undef LUT_AT
    }
    """

    init(device: MTLDevice? = nil) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else {
            throw MetalLUTError.deviceUnavailable
        }
        self.device = device
        let options = MTLCompileOptions()
        options.fastMathEnabled = false
        let library = try device.makeLibrary(source: Self.shaderSource, options: options)
        guard let function = library.makeFunction(name: "lutTrilinear") else {
            throw MetalLUTError.functionMissing("lutTrilinear")
        }
        self.pipelineState = try device.makeComputePipelineState(function: function)
        guard let queue = device.makeCommandQueue() else {
            throw MetalLUTError.commandFailed
        }
        self.queue = queue
    }

    /// 对整图做 LUT 三线性采样（输入输出均为 Float32 RGB 交错，[0,1] 值域）。
    func sample(_ image: FloatImage, lut: LUT3D) throws -> FloatImage {
        let count = image.width * image.height
        let byteCount = count * 3 * MemoryLayout<Float>.stride
        guard let inputBuffer = device.makeBuffer(bytes: image.pixels, length: byteCount, options: .storageModeShared),
              let outputBuffer = device.makeBuffer(length: byteCount, options: .storageModeShared),
              let lutBuffer = device.makeBuffer(bytes: lut.data,
                                                length: lut.data.count * MemoryLayout<Float>.stride,
                                                options: .storageModeShared),
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { throw MetalLUTError.commandFailed }

        var size = Int32(lut.size)
        encoder.setComputePipelineState(pipelineState)
        encoder.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputBuffer, offset: 0, index: 1)
        encoder.setBuffer(lutBuffer, offset: 0, index: 2)
        encoder.setBytes(&size, length: MemoryLayout<Int32>.stride, index: 3)
        let threads = MTLSize(width: count, height: 1, depth: 1)
        let perGroup = MTLSize(width: min(256, pipelineState.maxTotalThreadsPerThreadgroup),
                               height: 1, depth: 1)
        encoder.dispatchThreads(threads, threadsPerThreadgroup: perGroup)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { throw MetalLUTError.commandFailed }

        let out = outputBuffer.contents().bindMemory(to: Float.self, capacity: count * 3)
        return FloatImage(width: image.width, height: image.height,
                          pixels: Array(UnsafeBufferPointer(start: out, count: count * 3)))
    }
}
