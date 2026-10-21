//
//  MetalPreviewRenderer.swift
//  IFC Cam
//
//  计划 F2 Step 3：30fps 实时滤镜预览（真机 CADisplayLink/帧计数实测）。
//
//  GPU 端到端：相机 CVPixelBuffer（bgra8Unorm，sRGB 编码原值）→ compute 级一次完成
//  完整预览链（srgb→linear → EV 增益 → linear→srgb → 响应曲线分段线性 → clip →
//  3D LUT 三线性采样）+ 竖屏旋转/Aspect-Fill 裁剪，写成与视图同尺寸的中间纹理；
//  render pass 1:1 上屏。公式与 CPU 参考管线（Pipeline.applyEV / applyResponseCurve /
//  applyLUT）逐条对齐，着色器 fastMathEnabled=false；装配侧共用同一份
//  Pipeline.Configuration 语义（EV + 配方曲线 + LUT；颗粒/光晕不入预览，同 previewGrade）。
//
//  线程模型：grade() 在相机视频队列调用（编码即返回，不 wait；在飞帧数 ≥2 直接丢帧），
//  draw() 在主线程 MTKViewDelegate 回调调用；同一 MTLCommandQueue 保证顺序。
//

import CoreVideo
import Metal
import MetalKit

enum MetalPreviewError: Error {
    /// Metal 不可用（此设备无 GPU 支持）
    case deviceUnavailable
    /// 着色器编译/函数缺失：%@
    case shaderFailed(String)
    /// GPU 资源创建失败
    case resourceFailed
}

extension MetalPreviewError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .deviceUnavailable: return "Metal 不可用（此设备无 GPU 支持）"
        case .shaderFailed(let name): return "着色器失败：\(name)"
        case .resourceFailed: return "GPU 资源创建失败"
        }
    }
}

/// 相机帧 → 滤镜纹理的 GPU 渲染器（F2 Step 3 真机帧率验证）。
nonisolated final class MetalPreviewRenderer: @unchecked Sendable {

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var textureCache: CVMetalTextureCache?
    private let gradePipeline: MTLComputePipelineState
    private let blitPipeline: MTLRenderPipelineState

    // 装配可在切卷时写入；grade 在视频队列读取快照。
    private let configurationLock = NSLock()
    private var params = PreviewParams(evGain: 1, curveCount: 0, hasLUT: 0, lutSize: 0)
    private var curveBuffer: MTLBuffer?
    private var lutBuffer: MTLBuffer?

    // grade → draw 交接（NSLock 保护）
    private let swapLock = NSLock()
    private var gradedTexture: MTLTexture?
    private var gradedSize: CGSize = .zero

    // 视图尺寸（MTKView drawableSizeWillChange 写入；grade 读取）
    private let viewportLock = NSLock()
    private var _viewport: CGSize = .zero
    var viewport: CGSize {
        get { viewportLock.lock(); defer { viewportLock.unlock() }; return _viewport }
        set { viewportLock.lock(); _viewport = newValue; viewportLock.unlock() }
    }

    // 背压：在飞 grade 帧数 ≥2 时直接丢帧（配合 alwaysDiscardsLateVideoFrames）
    private let flightLock = NSLock()
    private var inFlight = 0

    // 帧计数（帧率实测读数；snapshotCounts 读取）
    private let countsLock = NSLock()
    private var gradedCount = 0
    private var drawnCount = 0
    /// （已 grade 帧数, 已上屏帧数）累计值，调用方按秒取差即 fps。
    func snapshotCounts() -> (graded: Int, drawn: Int) {
        countsLock.lock()
        defer { countsLock.unlock() }
        return (gradedCount, drawnCount)
    }

    private struct PreviewParams {
        var evGain: Float
        var curveCount: Int32
        var hasLUT: Int32
        var lutSize: Int32
    }

    // MARK: - 着色器

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct PreviewParams {
        float evGain;
        int curveCount;
        int hasLUT;
        int lutSize;
    };

    // 与 Pipeline.srgbToLinear / linearToSrgb 同一公式
    static float srgbToLinear(float x) {
        float c = max(x, 0.0f);
        if (c <= 0.04045f) return c / 12.92f;
        return pow((c + 0.055f) / 1.055f, 2.4f);
    }
    static float linearToSrgb(float x) {
        float c = max(x, 0.0f);
        if (c <= 0.0031308f) return c * 12.92f;
        return 1.055f * pow(c, 1.0f / 2.4f) - 0.055f;
    }
    // 与 Pipeline.applyResponseCurve 同一分段线性语义（端点外夹取，输出 clip [0,1]）
    static float applyCurve(float x, device const float2* pts, int count) {
        if (x <= pts[0].x) return clamp(pts[0].y, 0.0f, 1.0f);
        if (x >= pts[count - 1].x) return clamp(pts[count - 1].y, 0.0f, 1.0f);
        int j = 1;
        while (x > pts[j].x) j++;
        float slope = (pts[j].y - pts[j - 1].y) / (pts[j].x - pts[j - 1].x);
        return clamp(pts[j - 1].y + slope * (x - pts[j - 1].x), 0.0f, 1.0f);
    }
    // 与 Pipeline.applyLUT / lutTrilinear 同一索引约定 [b,g,r]，R 最快
    static float3 lutSample(device const float* lut, int n, float3 c) {
        const float scale = float(n - 1);
        const float r = clamp(c.r, 0.0f, 1.0f) * scale;
        const float g = clamp(c.g, 0.0f, 1.0f) * scale;
        const float b = clamp(c.b, 0.0f, 1.0f) * scale;
        const int r0 = clamp(int(floor(r)), 0, n - 2);
        const int g0 = clamp(int(floor(g)), 0, n - 2);
        const int b0 = clamp(int(floor(b)), 0, n - 2);
        const float dr = r - float(r0);
        const float dg = g - float(g0);
        const float db = b - float(b0);
        #define LUT_AT(bb, gg, rr) (lut + 3u * (uint)((bb) * n * n + (gg) * n + (rr)))
        float3 out;
        for (int ch = 0; ch < 3; ch++) {
            const float c000 = LUT_AT(b0,     g0,     r0    )[ch];
            const float c001 = LUT_AT(b0,     g0,     r0 + 1)[ch];
            const float c010 = LUT_AT(b0,     g0 + 1, r0    )[ch];
            const float c011 = LUT_AT(b0,     g0 + 1, r0 + 1)[ch];
            const float c100 = LUT_AT(b0 + 1, g0,     r0    )[ch];
            const float c101 = LUT_AT(b0 + 1, g0,     r0 + 1)[ch];
            const float c110 = LUT_AT(b0 + 1, g0 + 1, r0    )[ch];
            const float c111 = LUT_AT(b0 + 1, g0 + 1, r0 + 1)[ch];
            const float c00 = c000 * (1.0f - dr) + c001 * dr;
            const float c01 = c010 * (1.0f - dr) + c011 * dr;
            const float c10 = c100 * (1.0f - dr) + c101 * dr;
            const float c11 = c110 * (1.0f - dr) + c111 * dr;
            const float c0 = c00 * (1.0f - dg) + c01 * dg;
            const float c1 = c10 * (1.0f - dg) + c11 * dg;
            out[ch] = c0 * (1.0f - db) + c1 * db;
        }
        #undef LUT_AT
        return out;
    }

    // 预览链一次完成：读源帧（BGRA 原值）→ 旋转裁剪 → EV → 曲线 → LUT → 写竖屏纹理
    kernel void gradeKernel(texture2d<float, access::sample> src [[texture(0)]],
                            texture2d<float, access::write> dst [[texture(1)]],
                            constant PreviewParams& params [[buffer(0)]],
                            device const float2* curvePts [[buffer(1)]],
                            device const float* lutData [[buffer(2)]],
                            uint2 gid [[thread_position_in_grid]]) {
        const uint dw = dst.get_width(), dh = dst.get_height();
        if (gid.x >= dw || gid.y >= dh) return;
        const float srcW = float(src.get_width());
        const float srcH = float(src.get_height());

        // 后置相机横向视频缓冲转竖屏：源图逆时针 90°，再 Aspect-Fill 居中裁剪。
        const float scale = max(float(dw) / srcH, float(dh) / srcW);
        const float visW = float(dw) / scale;   // 旋转后可见宽（源像素）
        const float visH = float(dh) / scale;   // 旋转后可见高（源像素）
        const float offX = (srcH - visW) * 0.5f;
        const float offY = (srcW - visH) * 0.5f;
        const float rx = offX + (float(gid.x) + 0.5f) * visW / float(dw);  // 旋转后 x ∈ [0, srcH]
        const float ry = offY + (float(gid.y) + 0.5f) * visH / float(dh);  // 旋转后 y ∈ [0, srcW]
        // 真机后置相机缓冲在该取样方向另带水平镜像：R(x, y) = S(srcW - y, srcH - x)。
        // 用源尺寸归一化，保持直立并与系统 CameraPreview 的左右位置一致。
        constexpr sampler s(filter::linear, address::clamp_to_edge, coord::normalized);
        const float2 suv = float2((srcW - ry) / srcW, (srcH - rx) / srcH);

        // .bgra8Unorm 的纹理采样已按通道语义返回 RGBA；不可再次交换 R/B。
        float3 c = src.sample(s, suv).rgb;
        // EV：线性光空间增益（对齐 applyEV：srgb→linear → ×2^ev → linear→srgb）
        c = float3(linearToSrgb(srgbToLinear(c.r) * params.evGain),
                   linearToSrgb(srgbToLinear(c.g) * params.evGain),
                   linearToSrgb(srgbToLinear(c.b) * params.evGain));
        // 响应曲线（sRGB 空间，三通道同一条）
        c = clamp(c, 0.0f, 1.0f);
        c = float3(applyCurve(c.r, curvePts, params.curveCount),
                   applyCurve(c.g, curvePts, params.curveCount),
                   applyCurve(c.b, curvePts, params.curveCount));
        // 3D LUT 三线性（对齐 clipped() 后采样）
        if (params.hasLUT != 0) {
            c = lutSample(lutData, params.lutSize, clamp(c, 0.0f, 1.0f));
        }
        dst.write(float4(c, 1.0f), gid);
    }

    // 1:1 上屏（grade 已完成旋转裁剪）
    struct BlitVaryings {
        float4 position [[position]];
        float2 uv;
    };
    vertex BlitVaryings blitVertex(uint vid [[vertex_id]]) {
        const float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
        const float2 tex[4] = { float2(0, 0),  float2(1, 0),  float2(0, 1), float2(1, 1) };
        BlitVaryings out;
        out.position = float4(pos[vid], 0, 1);
        out.uv = tex[vid];
        return out;
    }
    fragment float4 blitFragment(BlitVaryings in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]]) {
        constexpr sampler s(filter::nearest, coord::normalized);
        return tex.sample(s, in.uv);
    }
    """

    // MARK: - 初始化

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalPreviewError.deviceUnavailable
        }
        self.device = device
        let options = MTLCompileOptions()
        options.fastMathEnabled = false
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: options)
        } catch {
            throw MetalPreviewError.shaderFailed("\(error.localizedDescription)")
        }
        guard let gradeFn = library.makeFunction(name: "gradeKernel"),
              let blitV = library.makeFunction(name: "blitVertex"),
              let blitF = library.makeFunction(name: "blitFragment") else {
            throw MetalPreviewError.shaderFailed("函数缺失")
        }
        gradePipeline = try device.makeComputePipelineState(function: gradeFn)
        let blitDesc = MTLRenderPipelineDescriptor()
        blitDesc.vertexFunction = blitV
        blitDesc.fragmentFunction = blitF
        blitDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        blitPipeline = try device.makeRenderPipelineState(descriptor: blitDesc)
        guard let queue = device.makeCommandQueue() else {
            throw MetalPreviewError.resourceFailed
        }
        self.queue = queue
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache) == kCVReturnSuccess else {
            throw MetalPreviewError.resourceFailed
        }
    }

    /// 装配滤镜：配方曲线 + LUT + EV（预览语义 = renderBias，硬件承载时为 0）。
    func setFilm(profile: FilmProfile, lut: LUT3D?, ev: Float) {
        configurationLock.lock()
        defer { configurationLock.unlock() }
        params.evGain = Float(pow(2.0, Double(ev + profile.evBias)))
        params.curveCount = Int32(profile.curve.count)
        var pts = profile.curve
        curveBuffer = device.makeBuffer(bytes: &pts,
                                        length: pts.count * MemoryLayout<SIMD2<Float>>.stride,
                                        options: .storageModeShared)
        if let lut {
            var data = lut.data
            lutBuffer = device.makeBuffer(bytes: &data,
                                          length: data.count * MemoryLayout<Float>.stride,
                                          options: .storageModeShared)
            params.lutSize = Int32(lut.size)
            params.hasLUT = 1
        } else {
            lutBuffer = nil
            params.hasLUT = 0
            params.lutSize = 0
        }
    }

    /// 正式拍摄页和成片共用 Pipeline.Configuration 的装配入口。
    func setConfiguration(_ configuration: Pipeline.Configuration) {
        setFilm(profile: configuration.profile, lut: configuration.lut, ev: configuration.ev)
    }

    // MARK: - grade（相机视频队列调用）

    /// 一帧相机画面走完整预览链。背压：在飞 ≥2 帧直接丢弃（测量语义 = 管线吃下的帧率）。
    func grade(_ pixelBuffer: CVPixelBuffer) {
        let viewport = self.viewport
        guard viewport.width > 0, viewport.height > 0,
              let cache = textureCache else { return }

        flightLock.lock()
        if inFlight >= 2 {
            flightLock.unlock()
            return
        }
        inFlight += 1
        flightLock.unlock()

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        var cvTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil, .bgra8Unorm,
                srcW, srcH, 0, &cvTex) == kCVReturnSuccess,
              let cvTexture = cvTex,
              let srcTex = CVMetalTextureGetTexture(cvTexture) else {
            flightLock.lock(); inFlight -= 1; flightLock.unlock()
            return
        }

        let dw = Int(viewport.width), dh = Int(viewport.height)
        swapLock.lock()
        if gradedSize != viewport {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: dw, height: dh, mipmapped: false)
            desc.usage = [.shaderWrite, .shaderRead]
            gradedTexture = device.makeTexture(descriptor: desc)
            gradedSize = viewport
        }
        let dstTex = gradedTexture
        swapLock.unlock()
        guard let dstTex,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            flightLock.lock(); inFlight -= 1; flightLock.unlock()
            return
        }

        configurationLock.lock()
        var p = params
        let curve = curveBuffer
        let lut = lutBuffer
        configurationLock.unlock()
        encoder.setComputePipelineState(gradePipeline)
        encoder.setTexture(srcTex, index: 0)
        encoder.setTexture(dstTex, index: 1)
        encoder.setBytes(&p, length: MemoryLayout<PreviewParams>.stride, index: 0)
        if let curve { encoder.setBuffer(curve, offset: 0, index: 1) }
        if let lut { encoder.setBuffer(lut, offset: 0, index: 2) }
        encoder.dispatchThreads(MTLSize(width: dw, height: dh, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        // cvTexture 保活至 GPU 完成（CVMetalTexture 持有着陆的 IOSurface）
        commandBuffer.addCompletedHandler { [cvTexture] _ in
            _ = cvTexture
            self.flightLock.lock()
            self.inFlight -= 1
            self.flightLock.unlock()
        }
        commandBuffer.commit()

        countsLock.lock()
        gradedCount += 1
        countsLock.unlock()
    }

    // MARK: - 上屏（主线程 MTKViewDelegate 回调）

    func draw(in view: MTKView) {
        swapLock.lock()
        let tex = gradedTexture
        swapLock.unlock()
        guard let tex,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(blitPipeline)
        encoder.setFragmentTexture(tex, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        countsLock.lock()
        drawnCount += 1
        countsLock.unlock()
    }

    #if DEBUG
    /// 测试专用：等待同一命令队列中已提交的 grade，读回输出中心像素。
    func readbackCenterRGBForTesting() -> SIMD3<Float>? {
        swapLock.lock()
        let texture = gradedTexture
        swapLock.unlock()
        guard let texture else { return nil }
        let buffer = device.makeBuffer(length: 4, options: .storageModeShared)
        guard let buffer,
              let commandBuffer = queue.makeCommandBuffer(),
              let encoder = commandBuffer.makeBlitCommandEncoder() else { return nil }
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0,
                     sourceOrigin: MTLOrigin(x: texture.width / 2, y: texture.height / 2, z: 0),
                     sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                     to: buffer, destinationOffset: 0, destinationBytesPerRow: 4,
                     destinationBytesPerImage: 4)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }
        let bytes = buffer.contents().assumingMemoryBound(to: UInt8.self)
        return SIMD3(Float(bytes[2]), Float(bytes[1]), Float(bytes[0])) / 255
    }
    #endif
}
