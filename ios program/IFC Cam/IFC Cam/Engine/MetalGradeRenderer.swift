//
//  MetalGradeRenderer.swift
//  IFC Cam
//
//  冲扫/成片的全分辨率 GPU 融合调色（生产路径）：EV → 响应曲线 → 3D LUT 三线性
//  → 颗粒 → clip → 量化，单 kernel 一次完成；输入 uint8 RGB、输出 uint8 RGBA
//  （直供 HEIF 编码，不再产生任何全尺寸 Float32 中间缓冲）。
//
//  动机（2026-10-22 真机事故）：CPU 参考路径在 24MP 原图上逐阶段复制数百 MB 浮点
//  缓冲（decode 三道拷贝 + EV/曲线/LUT/颗粒各一份 + QC 三次全排序），整卷冲洗时
//  内存峰值越限被 jetsam 强杀、界面卡死。本路径峰值 ≈ 输入 rgb8 + 输出 rgba8 + 噪声格，
//  单帧耗时从数十秒降到秒级。CPU 参考实现保留为基准/测试路径，语义不变。
//
//  数值口径：与 Pipeline.process 共用同一份 Pipeline.Configuration；fast-math 关闭；
//  公式逐节对应 CPU 版；容差按交接清单 F2（mean |Δ| ≤ 2/255、分通道均值差 < 0.5/255），
//  由 FastGradeTests 在基准图上对 CPU 参考输出实测把关。
//  颗粒双线性上采样系数直接复用 Pipeline.bilinearCoefficients（PIL 语义），
//  以 (offset, weight)×2 tap 数组传入 shader，融合求值与 CPU 两遍分离求值同构。
//

import Foundation
import Metal

enum MetalGradeError: Error, Equatable {
    /// Metal 不可用（此设备/模拟器无 GPU 支持）
    case deviceUnavailable
    /// 着色器函数缺失：%@
    case functionMissing(String)
    /// GPU 命令执行失败
    case commandFailed
    /// 噪声上采样窗口超过 shader 的 2 tap 设计（调用方应回落 CPU 路径）
    case unsupportedNoiseWindow

    var message: String {
        switch self {
        case .deviceUnavailable: return "Metal 不可用（此设备/模拟器无 GPU 支持）"
        case .functionMissing(let name): return "着色器函数缺失：\(name)"
        case .commandFailed: return "GPU 命令执行失败"
        case .unsupportedNoiseWindow: return "噪声上采样窗口超过 2 tap"
        }
    }
}

extension MetalGradeError: LocalizedError {
    var errorDescription: String? { message }
}

/// nonisolated：GPU 提交不占主 Actor。单例复用已编译 pipeline。
nonisolated final class MetalGradeRenderer: @unchecked Sendable {

    /// 生产路径共用实例；nil = Metal 不可用（调用方回落 CPU 参考路径）。
    static let shared = try? MetalGradeRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState

    // MARK: - shader 参数（Swift/Metal 两侧均为 4 字节字段顺序布局）

    struct GradeParams {
        var width: Int32 = 0
        var height: Int32 = 0
        var lutSize: Int32 = 0        // 0 = 无 LUT（直通）
        var curveCount: Int32 = 0
        var ev: Float = 0             // ev + evBias；0 = EV 直通（与 CPU applyEV 早退一致）
        var grainStrength: Float = 0  // ≤0 = 不加颗粒
        var grainW: Int32 = 0
        var grainH: Int32 = 0
        var inputStride: Int32 = 3    // RGB=3 / RGBA=4
        var rowOffset: Int32 = 0
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct GradeParams {
        int width;
        int height;
        int lutSize;
        int curveCount;
        float ev;
        float grainStrength;
        int grainW;
        int grainH;
        int inputStride;
        int rowOffset;
    };

    inline float srgbToLinear(float x) {
        const float c = max(x, 0.0f);
        if (c <= 0.04045f) return c / 12.92f;
        return pow((c + 0.055f) / 1.055f, 2.4f);
    }
    inline float linearToSrgb(float x) {
        const float c = max(x, 0.0f);
        if (c <= 0.0031308f) return c * 12.92f;
        return 1.055f * pow(c, 1.0f / 2.4f) - 0.055f;
    }
    // np.interp 语义：端点外夹取；分段线性
    inline float applyCurve(device const float2* pts, int count, float x) {
        if (x <= pts[0].x) return pts[0].y;
        if (x >= pts[count - 1].x) return pts[count - 1].y;
        int j = 1;
        while (x > pts[j].x) { j += 1; }
        const float slope = (pts[j].y - pts[j - 1].y) / (pts[j].x - pts[j - 1].x);
        return pts[j - 1].y + slope * (x - pts[j - 1].x);
    }

    kernel void gradeFused(
        device const uchar* input [[buffer(0)]],      // rgb8，width*height*3
        device uchar* output [[buffer(1)]],           // rgba8，width*height*4
        constant GradeParams& params [[buffer(2)]],
        device const float* lut [[buffer(3)]],        // lutSize^3*3，lutSize=0 时忽略
        device const float2* curve [[buffer(4)]],     // curveCount 个控制点
        device const float* noiseGrid [[buffer(5)]],  // grainW*grainH，[0,1]
        device const int2* xOffset [[buffer(6)]],     // width 个（已夹取的 2 tap 偏移）
        device const float2* xWeight [[buffer(7)]],   // width 个（不足 2 tap 补 0）
        device const int2* yOffset [[buffer(8)]],
        device const float2* yWeight [[buffer(9)]],
        uint2 gid [[thread_position_in_grid]])
    {
        const uint row = gid.y + (uint)params.rowOffset;
        if (gid.x >= (uint)params.width || row >= (uint)params.height) return;
        const uint p = row * (uint)params.width + gid.x;
        const uint base = p * (uint)params.inputStride;
        float3 v = float3(float(input[base]), float(input[base + 1u]), float(input[base + 2u])) / 255.0f;

        if (params.ev != 0.0f) {
            const float m = pow(2.0f, params.ev);
            v = float3(linearToSrgb(srgbToLinear(v.r) * m),
                       linearToSrgb(srgbToLinear(v.g) * m),
                       linearToSrgb(srgbToLinear(v.b) * m));
        }
        v = float3(clamp(applyCurve(curve, params.curveCount, v.r), 0.0f, 1.0f),
                   clamp(applyCurve(curve, params.curveCount, v.g), 0.0f, 1.0f),
                   clamp(applyCurve(curve, params.curveCount, v.b), 0.0f, 1.0f));

        if (params.lutSize > 0) {
            const int n = params.lutSize;
            const float scale = float(n - 1);
            const float r = clamp(v.r, 0.0f, 1.0f) * scale;
            const float g = clamp(v.g, 0.0f, 1.0f) * scale;
            const float b = clamp(v.b, 0.0f, 1.0f) * scale;
            const int r0 = clamp(int(floor(r)), 0, n - 2);
            const int g0 = clamp(int(floor(g)), 0, n - 2);
            const int b0 = clamp(int(floor(b)), 0, n - 2);
            const float dr = r - float(r0);
            const float dg = g - float(g0);
            const float db = b - float(b0);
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
                v[c] = c0 * (1.0f - db) + c1 * db;
            }
            #undef LUT_AT
        }

        if (params.grainStrength > 0.0f) {
            const int2 xo = xOffset[gid.x];
            const float2 xw = xWeight[gid.x];
            const int2 yo = yOffset[row];
            const float2 yw = yWeight[row];
            const float n01 = yw.x * (xw.x * noiseGrid[(uint)(yo.x) * (uint)params.grainW + (uint)(xo.x)]
                                    + xw.y * noiseGrid[(uint)(yo.x) * (uint)params.grainW + (uint)(xo.y)])
                            + yw.y * (xw.x * noiseGrid[(uint)(yo.y) * (uint)params.grainW + (uint)(xo.x)]
                                    + xw.y * noiseGrid[(uint)(yo.y) * (uint)params.grainW + (uint)(xo.y)]);
            const float n = n01 * 2.0f - 1.0f;
            const float lum = (v.r + v.g + v.b) / 3.0f;
            v = clamp(v + n * params.grainStrength * (1.0f - lum), 0.0f, 1.0f);
        }

        const uint ob = p * 4u;
        output[ob]      = uchar(min(max(v.r, 0.0f), 1.0f) * 255.0f);
        output[ob + 1u] = uchar(min(max(v.g, 0.0f), 1.0f) * 255.0f);
        output[ob + 2u] = uchar(min(max(v.b, 0.0f), 1.0f) * 255.0f);
        output[ob + 3u] = 255;
    }
    """

    init(device: MTLDevice? = nil) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else {
            throw MetalGradeError.deviceUnavailable
        }
        self.device = device
        let options = MTLCompileOptions()
        options.fastMathEnabled = false
        let library = try device.makeLibrary(source: Self.shaderSource, options: options)
        guard let function = library.makeFunction(name: "gradeFused") else {
            throw MetalGradeError.functionMissing("gradeFused")
        }
        self.pipelineState = try device.makeComputePipelineState(function: function)
        guard let queue = device.makeCommandQueue() else {
            throw MetalGradeError.commandFailed
        }
        self.queue = queue
    }

    // MetalPetal 的缓冲复用原则：大尺寸输入／输出按容量缓存，只更新本次像素内容。
    // 参考：https://github.com/MetalPetal/MetalPetal
    private let renderLock = NSLock()
    private var inputBuffer: MTLBuffer?
    private var outputBuffer: MTLBuffer?

    /// RGB 输入兼容入口（CPU／GPU 基准测试与小图 QC）。
    func render(width: Int, height: Int, rgb8: [UInt8],
                ev: Float, curve: [SIMD2<Float>], lut: LUT3D?,
                grainStrength: Float, grainSize: Int, seed: UInt64) throws -> [UInt8] {
        precondition(rgb8.count == width * height * 3)
        return try render(input: rgb8, channels: 3, width: width, height: height,
                          ev: ev, curve: curve, lut: lut,
                          grainStrength: grainStrength, grainSize: grainSize, seed: seed)
    }

    /// RGBA 生产入口：直接消费 ImageCodec.decodeRGBA8，不再额外拆出一份 RGB。
    func renderRGBA8(width: Int, height: Int, rgba8: [UInt8],
                     ev: Float, curve: [SIMD2<Float>], lut: LUT3D?,
                     grainStrength: Float, grainSize: Int, seed: UInt64) throws -> [UInt8] {
        precondition(rgba8.count == width * height * 4)
        return try render(input: rgba8, channels: 4, width: width, height: height,
                          ev: ev, curve: curve, lut: lut,
                          grainStrength: grainStrength, grainSize: grainSize, seed: seed)
    }

    /// 融合调色一次出片；同一 renderer 的调用串行，避免共享缓冲被并发覆盖。
    private func render(input: [UInt8], channels: Int, width: Int, height: Int,
                        ev: Float, curve: [SIMD2<Float>], lut: LUT3D?,
                        grainStrength: Float, grainSize: Int, seed: UInt64) throws -> [UInt8] {
        precondition(curve.count >= 2)
        renderLock.lock()
        defer { renderLock.unlock() }

        // 颗粒噪声格与双线性系数（PIL 语义，CPU 预生成；格很小，成本可忽略）
        var params = GradeParams()
        params.width = Int32(width)
        params.height = Int32(height)
        params.ev = ev
        params.grainStrength = grainStrength
        params.inputStride = Int32(channels)
        var noiseGrid: [Float] = []
        var xOff = [SIMD2<Int32>]()
        var xW = [SIMD2<Float>]()
        var yOff = [SIMD2<Int32>]()
        var yW = [SIMD2<Float>]()
        if grainStrength > 0 {
            let grain = Pipeline.grainNoiseGrid(width: width, height: height,
                                                cellSize: grainSize, seed: seed)
            params.grainW = Int32(grain.gw)
            params.grainH = Int32(grain.gh)
            noiseGrid = grain.grid
            func taps(_ coefficients: [(offset: Int, weights: [Double])], limit: Int) throws
                -> (offsets: [SIMD2<Int32>], weights: [SIMD2<Float>]) {
                var offsets: [SIMD2<Int32>] = []
                var weights: [SIMD2<Float>] = []
                offsets.reserveCapacity(coefficients.count)
                weights.reserveCapacity(coefficients.count)
                for c in coefficients {
                    guard c.weights.count <= 2 else { throw MetalGradeError.unsupportedNoiseWindow }
                    let o0 = c.offset
                    let o1 = min(c.offset + 1, limit - 1)
                    offsets.append(SIMD2(Int32(o0), Int32(o1)))
                    weights.append(SIMD2(Float(c.weights.first ?? 0),
                                         c.weights.count > 1 ? Float(c.weights[1]) : 0))
                }
                return (offsets, weights)
            }
            let cx = try taps(Pipeline.bilinearCoefficients(inSize: grain.gw, outSize: width), limit: grain.gw)
            let cy = try taps(Pipeline.bilinearCoefficients(inSize: grain.gh, outSize: height), limit: grain.gh)
            xOff = cx.offsets; xW = cx.weights; yOff = cy.offsets; yW = cy.weights
        }

        let lutData = lut?.data ?? []
        params.lutSize = Int32(lut?.size ?? 0)
        params.curveCount = Int32(curve.count)

        // makeBuffer 不接受空数组指针；未启用的输入给 1 元素占位（shader 侧对应开关关闭）
        let lutBytes = lutData.isEmpty ? [Float(0)] : lutData
        let noiseBytes = noiseGrid.isEmpty ? [Float(0)] : noiseGrid
        let xOffBytes = xOff.isEmpty ? [SIMD2<Int32>(0, 0)] : xOff
        let xWBytes = xW.isEmpty ? [SIMD2<Float>(0, 0)] : xW
        let yOffBytes = yOff.isEmpty ? [SIMD2<Int32>(0, 0)] : yOff
        let yWBytes = yW.isEmpty ? [SIMD2<Float>(0, 0)] : yW

        let pixelCount = width * height
        let inputLength = pixelCount * channels
        let outputLength = pixelCount * 4
        if inputBuffer == nil || inputBuffer!.length < inputLength {
            inputBuffer = device.makeBuffer(length: inputLength, options: .storageModeShared)
        }
        if outputBuffer == nil || outputBuffer!.length < outputLength {
            outputBuffer = device.makeBuffer(length: outputLength, options: .storageModeShared)
        }
        guard let inputBuffer, let outputBuffer,
              let lutBuffer = device.makeBuffer(bytes: lutBytes,
                                                length: lutBytes.count * MemoryLayout<Float>.stride,
                                                options: .storageModeShared),
              let curveBuffer = device.makeBuffer(bytes: curve,
                                                  length: curve.count * MemoryLayout<SIMD2<Float>>.stride,
                                                  options: .storageModeShared),
              let noiseBuffer = device.makeBuffer(bytes: noiseBytes,
                                                  length: noiseBytes.count * MemoryLayout<Float>.stride,
                                                  options: .storageModeShared),
              let xOffBuffer = device.makeBuffer(bytes: xOffBytes,
                                                 length: xOffBytes.count * MemoryLayout<SIMD2<Int32>>.stride,
                                                 options: .storageModeShared),
              let xWBuffer = device.makeBuffer(bytes: xWBytes,
                                               length: xWBytes.count * MemoryLayout<SIMD2<Float>>.stride,
                                               options: .storageModeShared),
              let yOffBuffer = device.makeBuffer(bytes: yOffBytes,
                                                 length: yOffBytes.count * MemoryLayout<SIMD2<Int32>>.stride,
                                                 options: .storageModeShared),
              let yWBuffer = device.makeBuffer(bytes: yWBytes,
                                               length: yWBytes.count * MemoryLayout<SIMD2<Float>>.stride,
                                               options: .storageModeShared)
        else { throw MetalGradeError.commandFailed }

        input.withUnsafeBytes { bytes in
            memcpy(inputBuffer.contents(), bytes.baseAddress!, inputLength)
        }
        let group = MTLSize(width: 16,
                            height: max(1, min(16, pipelineState.maxTotalThreadsPerThreadgroup / 16)),
                            depth: 1)
        // Split large photos into short GPU submissions. A single 24MP command
        // monopolized the shared GPU and made the entire phone appear frozen.
        // MPS also recommends batching work while avoiding one long GPU wait:
        // https://github.com/mstg/iOS-full-sdk/blob/master/iPhoneOS9.3.sdk/System/Library/Frameworks/MetalPerformanceShaders.framework/Headers/MetalPerformanceShaders.h
        let rowsPerBatch = 256
        for row in stride(from: 0, to: height, by: rowsPerBatch) {
            // iPhone background tasks cannot submit Metal GPU work. Stop at a
            // command boundary; the developing processor retries on CPU.
            // https://developer.apple.com/forums/thread/797538
            guard DevelopWorkloadPolicy.shared.isForeground else {
                throw DevelopGPUDeferredToCPU()
            }
            params.rowOffset = Int32(row)
            guard let commandBuffer = queue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeComputeCommandEncoder()
            else { throw MetalGradeError.commandFailed }
            encoder.setComputePipelineState(pipelineState)
            encoder.setBuffer(inputBuffer, offset: 0, index: 0)
            encoder.setBuffer(outputBuffer, offset: 0, index: 1)
            encoder.setBytes(&params, length: MemoryLayout<GradeParams>.stride, index: 2)
            encoder.setBuffer(lutBuffer, offset: 0, index: 3)
            encoder.setBuffer(curveBuffer, offset: 0, index: 4)
            encoder.setBuffer(noiseBuffer, offset: 0, index: 5)
            encoder.setBuffer(xOffBuffer, offset: 0, index: 6)
            encoder.setBuffer(xWBuffer, offset: 0, index: 7)
            encoder.setBuffer(yOffBuffer, offset: 0, index: 8)
            encoder.setBuffer(yWBuffer, offset: 0, index: 9)
            encoder.dispatchThreads(MTLSize(width: width, height: min(rowsPerBatch, height - row), depth: 1),
                                    threadsPerThreadgroup: group)
            encoder.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            guard commandBuffer.status == .completed else {
                if !DevelopWorkloadPolicy.shared.isForeground {
                    throw DevelopGPUDeferredToCPU()
                }
                throw MetalGradeError.commandFailed
            }
            // A short gap leaves display and system work room without the old
            // 6 ms delay after every 256 rows.
            if height > rowsPerBatch { Thread.sleep(forTimeInterval: 0.001) }
        }

        let out = outputBuffer.contents().bindMemory(to: UInt8.self, capacity: outputLength)
        return Array(UnsafeBufferPointer(start: out, count: outputLength))
    }
}
