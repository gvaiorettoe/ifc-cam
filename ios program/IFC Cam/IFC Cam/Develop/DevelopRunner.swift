//
//  DevelopRunner.swift
//  IFC Cam
//
//  计划 F4：冲扫任务执行器——逐张处理、逐张提交进度、断点续冲。
//
//  语义对齐 Web 计划 B Task 5（技术修正 #4）：
//  - 任务入库（develop_tasks 表），queued/running 重启后自动续跑；
//  - 逐张提交：帧结果 + done_count/failed_count 单事务落库后才处理下一张；
//  - 重试跳过 render_status 为 rendered/degraded 的帧（不覆盖已验证成片），只补 failed/pending；
//  - running 一律视为中断（进程死于任一点都可恢复）。
//
//  崩溃注入：phaseHook 在两个边界各有一个埋点（成片文件已写、帧事务已提交），
//  抛 InjectedDevelopKill 即模拟 kill -9——不做任何清理直接中断 pump。
//

import Foundation

/// 冲扫序列的崩溃注入点。
enum DevelopPhase: Sendable, Equatable {
    /// 帧的成片文件已写盘（rename+fsync 完成）、DB 事务未提交——孤儿成片窗口。
    case afterFileWrite(frameID: Int64)
    /// 帧结果 + 任务进度已提交——「处理到第 N 张时强杀」的埋点。
    case afterFrameCommit(frameID: Int64)
}

/// 测试注入的「强杀」。runner 对它不做帧级失败处理，直接上抛中断泵（进程死亡语义）。
struct InjectedDevelopKill: Error, Sendable, Equatable {
    let phase: DevelopPhase
}

/// 一张帧的渲染产出。
struct RenderOutput: Sendable {
    let data: Data
    /// false → rendered；true → degraded（管线分级回退落成片但降级，重试不覆盖）。
    let degraded: Bool
    let qcReasons: [String]
}

/// 冲扫任务执行器。正式任务与拍后预渲染共用同一个串行泵，正式任务始终优先。
nonisolated final class DevelopRunner: @unchecked Sendable {

    /// 渲染一帧。抛错 = 正式帧标 failed；预渲染保留 pending，等待正式冲洗重试。
    typealias Processor = (Roll, Frame, Data) async throws -> RenderOutput

    let rollStore: RollStore
    let photoStore: PhotoStore
    let processor: Processor

    /// 测试钩子：在注入点同步回调，抛 InjectedDevelopKill 即模拟强杀。
    var phaseHook: ((DevelopPhase) throws -> Void)?

    // 泵互斥与预渲染队列（NSLock 保护，非 MainActor）。
    private let pumpLock = NSLock()
    private var pumping = false
    private var drainRequested = false
    private var preRenderQueue: [Int64] = []
    private var preRenderSet: Set<Int64> = []

    // 最近一次 pump 的证据计数（真机验证「不重复渲染」的读数）。
    private let statsLock = NSLock()
    private var statsRendered = 0
    private var statsSkipped = 0
    private var statsTaskIDs: Set<Int64> = []
    /// 本次泵实际新渲染张数 / 跳过已渲染张数。
    var lastPumpStats: (rendered: Int, skipped: Int) {
        statsLock.lock()
        defer { statsLock.unlock() }
        return (statsRendered, statsSkipped)
    }
    /// 本次串行泵实际处理的正式任务，供中枢补齐快速任务的终态通知。
    var lastPumpTaskIDs: Set<Int64> {
        statsLock.lock()
        defer { statsLock.unlock() }
        return statsTaskIDs
    }

    init(rollStore: RollStore, photoStore: PhotoStore, processor: @escaping Processor) {
        self.rollStore = rollStore
        self.photoStore = photoStore
        self.processor = processor
    }

    // MARK: - 入队

    /// 封卷并创建冲扫任务（幂等：已有 queued/running 任务的卷直接复用，不重复建单）。
    /// 返回任务 id。卷非拍摄中或未拍一张 → 返回 nil（对齐 Web 409 语义由调用层兜底）。
    @discardableResult
    func enqueueDevelop(rollID: Int64) throws -> Int64? {
        // 幂等在前：developing 中重复调用也应复用既有任务而不是被 shooting 守卫挡掉
        if let existing = try rollStore.latestDevelopTask(rollID: rollID),
           ["queued", "running"].contains(existing.status) {
            return existing.id
        }
        guard let roll = try rollStore.roll(rollID),
              roll.status == "shooting", roll.shotCount > 0 else { return nil }
        var frames = try rollStore.frames(rollID: rollID)
        guard !frames.isEmpty else { return nil }

        // 漏光必须在封卷时生成；若拍后已预渲染，先让无漏光旧片失效。
        if let leakSeq = roll.lightLeakSeq,
           let target = frames.first(where: { $0.seq == leakSeq }),
           ["rendered", "degraded"].contains(target.renderStatus),
           let frameID = target.id {
            if let oldPath = try rollStore.invalidateRenderedFrame(frameID: frameID) {
                rollStore.deleteRendered(oldPath)
            }
            frames = try rollStore.frames(rollID: rollID)
        }

        var sealed = roll
        sealed.status = "developing"
        sealed.sealedAt = .now   // W6：封卷时刻（与冲洗完成 developedAt 各自独立）
        try rollStore.updateRoll(sealed)
        var task = DevelopTask(rollID: rollID, total: frames.count)
        task.doneCount = frames.filter { ["rendered", "degraded"].contains($0.renderStatus) }.count
        return try rollStore.createDevelopTask(task)
    }

    /// 拍后预渲染入队并去重；只保存帧，不创建冲洗任务。
    func enqueuePreRender(frameID: Int64) {
        pumpLock.lock()
        if !preRenderSet.contains(frameID) {
            preRenderSet.insert(frameID)
            preRenderQueue.append(frameID)
        }
        if pumping { drainRequested = true }
        pumpLock.unlock()
    }

    /// 失败帧重试：为 failed/pending 帧建新任务（total = 待补张数），返回新任务 id。
    /// 没有可重试帧 → nil。幂等同 enqueueDevelop。
    @discardableResult
    func retryFailed(rollID: Int64) throws -> Int64? {
        if let existing = try rollStore.latestDevelopTask(rollID: rollID),
           ["queued", "running"].contains(existing.status) {
            return existing.id
        }
        let retryable = try rollStore.frames(rollID: rollID)
            .filter { $0.renderStatus == "failed" || $0.renderStatus == "pending" }
        guard !retryable.isEmpty else { return nil }
        return try rollStore.createDevelopTask(DevelopTask(rollID: rollID, total: retryable.count))
    }

    // MARK: - 泵

    /// 串行处理正式任务与预渲染。并发调用会等待当前泵收尾，确保后到的正式任务
    /// 不会被一次「正在预渲染」提前返回吞掉；渲染与文件 I/O 均不占 MainActor。
    @concurrent
    func pump() async throws {
        while true {
            pumpLock.lock()
            if pumping {
                drainRequested = true
                pumpLock.unlock()
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(10))
                continue
            }
            pumping = true
            drainRequested = false
            pumpLock.unlock()
            break
        }

        statsLock.lock()
        statsRendered = 0
        statsSkipped = 0
        statsTaskIDs = []
        statsLock.unlock()

        do {
            while true {
                // 取消（后台任务到期 / 调用方取消）在每轮开头生效：已提交的帧与任务进度保留，
                // 任务停在 running，下次 pump 续跑。
                try Task.checkCancellation()
                // 每一轮先查持久化正式任务，再考虑预渲染。
                if let task = try rollStore.unfinishedDevelopTasks().first {
                    statsLock.lock()
                    if let id = task.id { statsTaskIDs.insert(id) }
                    statsLock.unlock()
                    try await run(taskID: task.id!)
                    continue
                }
                if let frameID = dequeuePreRender() {
                    try await renderPreRender(frameID: frameID)
                    await Task.yield()
                    continue
                }

                pumpLock.lock()
                if drainRequested {
                    drainRequested = false
                    pumpLock.unlock()
                    continue
                }
                pumping = false
                pumpLock.unlock()
                return
            }
        } catch {
            pumpLock.lock()
            pumping = false
            pumpLock.unlock()
            throw error
        }
    }

    private func dequeuePreRender() -> Int64? {
        pumpLock.lock()
        defer { pumpLock.unlock() }
        guard !preRenderQueue.isEmpty else { return nil }
        let id = preRenderQueue.removeFirst()
        preRenderSet.remove(id)
        return id
    }

    private func run(taskID: Int64) async throws {
        guard let task = try rollStore.developTask(taskID),
              let roll = try rollStore.roll(task.rollID) else { return }
        try rollStore.markTaskRunning(taskID)

        // rendered/degraded 帧直接跳过；整卷任务先按真实状态重建计数。
        let frames = try rollStore.frames(rollID: roll.id!)
        try rollStore.rebaseFullTaskProgress(taskID: taskID, frames: frames)
        let done = frames.filter { ["rendered", "degraded"].contains($0.renderStatus) }
        let todo = frames.filter { !["rendered", "degraded"].contains($0.renderStatus) }
        statsLock.lock()
        statsSkipped += done.count
        statsLock.unlock()

        do {
            for frame in todo {
                try Task.checkCancellation()
                try await renderOne(frame: frame, roll: roll, taskID: taskID)
                // 全分辨率渲染/编码会长时间占用协作线程池；每张提交后交还调度机会。
                await Task.yield()
                if let interval = DevelopWorkloadPolicy.shared.intervalAfterFrame() {
                    try await Task.sleep(for: interval)
                }
            }
            try rollStore.completeTaskAndRoll(taskID: taskID, rollID: roll.id!)
        } catch let kill as InjectedDevelopKill {
            throw kill  // 模拟 kill -9：任务停 running，落库进度保持，不收尾
        } catch let cancellation as CancellationError {
            // 优雅取消：任务停 running、已提交帧保留，下次 pump 续跑。
            // 必须上抛让 pump 退出：原先在此 return，pump 又取到同一个 running 任务，
            // 而取消标志不会复位，于是空转死循环、反复改写任务行，isPumping 永不归零，
            // 根视图的冲洗遮罩一直锁住界面（2026-11-10 审查用临时测试复现）。
            // 后台任务到期时 expirationHandler 会取消这里的工作，要求进行中的工作尽快收尾：
            // https://developer.apple.com/documentation/backgroundtasks/bgtask/expirationhandler
            throw cancellation
        } catch {
            try rollStore.markTaskFailed(taskID, error: "\(error)")
        }
    }

    private func renderPreRender(frameID: Int64) async throws {
        guard let frame = try rollStore.frame(frameID),
              frame.renderStatus == "pending",
              let roll = try rollStore.roll(frame.rollID),
              roll.status == "shooting" else { return }
        do {
            guard let photoID = frame.photoID,
                  let record = try photoStore.photo(id: photoID) else {
                throw RenderFrameError.missingPhoto
            }
            let data = try photoStore.loadData(record)
            let output = try await processor(roll, frame, data)
            let name = try rollStore.saveRendered(output.data)
            try phaseHook?(.afterFileWrite(frameID: frameID))
            do {
                let committed = try rollStore.commitPreRenderedFrame(
                    frameID: frameID,
                    renderStatus: output.degraded ? "degraded" : "rendered",
                    renderedPath: name,
                    qcReasons: output.qcReasons
                )
                guard committed else {
                    rollStore.deleteRendered(name)
                    return
                }
            } catch {
                rollStore.deleteRendered(name)
                throw error
            }
            statsLock.lock()
            statsRendered += 1
            statsLock.unlock()
            try phaseHook?(.afterFrameCommit(frameID: frameID))
        } catch let kill as InjectedDevelopKill {
            throw kill
        } catch let cancellation as CancellationError where Task.isCancelled {
            throw cancellation  // 取消让泵退出；本帧保持 pending
        } catch {
            // best-effort：保留 pending，不污染正式任务计数；正式冲洗会重新处理。
        }
    }

    private func renderOne(frame: Frame, roll: Roll, taskID: Int64) async throws {
        do {
            guard let photoID = frame.photoID,
                  let record = try photoStore.photo(id: photoID) else {
                throw RenderFrameError.missingPhoto
            }
            let data = try photoStore.loadData(record)
            let output = try await processor(roll, frame, data)

            // 1) 成片落盘（tmp → fsync → rename → dir fsync）
            let name = try rollStore.saveRendered(output.data)
            try phaseHook?(.afterFileWrite(frameID: frame.id!))

            // 2) 帧结果 + 任务进度单事务提交；失败则回滚已落盘文件
            do {
                try rollStore.commitFrameResult(
                    frameID: frame.id!,
                    renderStatus: output.degraded ? "degraded" : "rendered",
                    renderedPath: name,
                    qcReasons: output.qcReasons,
                    taskID: taskID,
                    renderedOK: true
                )
            } catch {
                rollStore.deleteRendered(name)
                throw error
            }
            statsLock.lock()
            statsRendered += 1
            statsLock.unlock()
            try phaseHook?(.afterFrameCommit(frameID: frame.id!))
        } catch let kill as InjectedDevelopKill {
            throw kill
        } catch let cancellation as CancellationError where Task.isCancelled {
            // 渲染被取消不是失败：本帧保持 pending、不计 failed，续跑时重渲。
            throw cancellation
        } catch {
            // 真实帧失败（解码/渲染/落盘）：标 failed，继续下一帧
            try rollStore.commitFrameResult(
                frameID: frame.id!,
                renderStatus: "failed",
                renderedPath: nil,
                qcReasons: ["\(error)"],
                taskID: taskID,
                renderedOK: false
            )
        }
    }

    enum RenderFrameError: Error {
        case missingPhoto
    }
}

// MARK: - 生产渲染（真管线；调试验证页用带节拍的降级版，见 LabView）

extension DevelopRunner {
    /// 真实冲扫：按卷配方 + LUT + 帧 EV 出 HEIF 成片。
    /// 生产默认走 GPU 融合快路径（MetalGradeRenderer + FastDevelop，2026-10-22 卡死崩溃
    /// 事故后的实现：单帧秒级、峰值内存约为 CPU 参考路径的 1/3）；
    /// Metal 不可用或配方开启光晕时回落 CPU 参考路径（Pipeline.process，基准口径不变）。
    static func liveProcessor(bundle: Bundle = .main) -> Processor {
        let renderer = MetalGradeRenderer.shared
        // A roll reuses one .cube for every frame. Parse once per processor rather
        // than reading and parsing the same LUT for every rendered photo.
        // GPU LUT reuse follows the same resource-lifetime pattern as MetalForge:
        // https://github.com/letbakty/MetalForge
        let lutCache = NSCache<NSString, LUTBox>()
        return { roll, frame, data in
            try autoreleasepool {
                let filmID = roll.filmID ?? ""
                var profile = try Profiles.loadBundled(id: filmID, bundle: bundle)
                profile.grainStrength = 0
                let lut: LUT3D
                if let cached = lutCache.object(forKey: filmID as NSString) {
                    lut = cached.value
                } else {
                    lut = try loadBundledLUT(id: filmID, bundle: bundle)
                    lutCache.setObject(LUTBox(lut), forKey: filmID as NSString)
                }
                let configuration = Pipeline.Configuration(
                    profile: profile,
                    lut: lut,
                    ev: Float(frame.ev),
                    seed: UInt64(bitPattern: frame.id ?? 0)
                )
                if let renderer, !profile.halationEnabled,
                   DevelopWorkloadPolicy.shared.isForeground {
                    do {
                        let decoded = try ImageCodec.decodeRGBA8(data)
                        let result = try FastDevelop.processRGBA8(
                            width: decoded.width, height: decoded.height, rgba8: decoded.rgba,
                            originalData: data, configuration: configuration, renderer: renderer)
                        let pixels = roll.lightLeakSeq == frame.seq
                            ? RewindLightLeak.apply(to: result.rgba8, width: result.width, height: result.height)
                            : result.rgba8
                        let encoded = try ImageCodec.encodeHEIF(
                            rgba8: pixels, width: result.width, height: result.height)
                        return RenderOutput(
                            data: encoded,
                            degraded: result.status != .full,
                            qcReasons: result.qcReasons
                        )
                    } catch is DevelopGPUDeferredToCPU {
                        // No background GPU on iPhone: restart this uncommitted
                        // frame on the CPU instead of marking it failed.
                        // https://github.com/ManifoldKit/ManifoldKit/issues/1713
                    }
                }
                // CPU 参考路径（基准/测试口径；Metal 缺失或光晕配方时兜底）
                let image = try ImageCodec.decode(data)
                let result = Pipeline.process(image, configuration: configuration)
                let finishedImage = roll.lightLeakSeq == frame.seq
                    ? RewindLightLeak.apply(to: result.image) : result.image
                let encoded = try ImageCodec.encodeHEIF(finishedImage)
                return RenderOutput(
                    data: encoded,
                    degraded: result.status != .full,
                    qcReasons: result.qcReasons
                )
            }
        }
    }

    private final class LUTBox {
        let value: LUT3D
        init(_ value: LUT3D) { self.value = value }
    }

    /// 与 Profiles.loadBundled 同一路径规则的 .cube 加载。
    private static func loadBundledLUT(id: String, bundle: Bundle) throws -> LUT3D {
        guard let url = bundle.url(forResource: id, withExtension: "cube", subdirectory: "Resources/Films")
                ?? bundle.url(forResource: id, withExtension: "cube") else {
            throw ProfileParseError.missingField("资源 \(id).cube")
        }
        return try LUTParser.parse(String(contentsOf: url, encoding: .utf8))
    }
}

/// 回卷漏光只在被抽中的首段画格成片末端叠加，原始照片文件始终保持原样。
nonisolated enum RewindLightLeak {
    private static func strength(x: Int, y: Int, width: Int, height: Int) -> Float {
        let horizontal = max(0, 1 - Float(x) / max(Float(width) * 0.28, 1))
        let vertical = 0.75 + 0.25 * sin(Float(y) / max(Float(height), 1) * .pi)
        return 0.22 * horizontal * horizontal * vertical
    }

    static func apply(to image: FloatImage) -> FloatImage {
        var output = image
        for y in 0..<image.height {
            for x in 0..<min(image.width, Int(Float(image.width) * 0.28) + 1) {
                let amount = strength(x: x, y: y, width: image.width, height: image.height)
                let i = (y * image.width + x) * 3
                output.pixels[i] = min(1, output.pixels[i] + amount)
                output.pixels[i + 1] = min(1, output.pixels[i + 1] + amount * 0.48)
                output.pixels[i + 2] = min(1, output.pixels[i + 2] + amount * 0.12)
            }
        }
        return output
    }

    static func apply(to rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        var output = rgba
        for y in 0..<height {
            for x in 0..<min(width, Int(Float(width) * 0.28) + 1) {
                let amount = strength(x: x, y: y, width: width, height: height)
                let i = (y * width + x) * 4
                output[i] = UInt8(min(255, Float(output[i]) + amount * 255))
                output[i + 1] = UInt8(min(255, Float(output[i + 1]) + amount * 122))
                output[i + 2] = UInt8(min(255, Float(output[i + 2]) + amount * 31))
            }
        }
        return output
    }
}
