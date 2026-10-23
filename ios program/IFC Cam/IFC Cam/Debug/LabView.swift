//
//  LabView.swift
//  IFC Cam
//
//  技术验证（调试）页：计划 F 真机验证入口。
//  提供单拍、约 2 张/秒连拍 100 张（供中途强杀进程测试）、启动恢复计数显示。
//  照片保存在 Documents/lab-captures/，与产品数据隔离；上架前移除本页。
//

import Combine
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class LabViewModel: ObservableObject {
    private(set) var store: PhotoStore?
    @Published var savedCount = 0
    @Published var recoveryText = "未执行启动恢复"
    @Published var lastError: String?
    @Published var isBursting = false
    @Published var burstDone = 0

    var statusText: String {
        "已保存 \(savedCount) 张 · \(recoveryText)"
    }

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("lab-captures", isDirectory: true)
        do {
            let store = try PhotoStore(directory: dir)
            let report = try store.recover()
            let verify = try store.verify()
            self.store = store
            savedCount = try store.count()
            recoveryText = "启动恢复：tmp \(report.removedTmpFiles) · 孤儿文件 \(report.orphanFiles) · 孤儿记录 \(report.orphanRecords)"
                + "｜一致性：记录 \(verify.recordCount) · 文件 \(verify.fileCount)"
                + " · 缺失 \(verify.recordsMissingFile.count + verify.filesMissingRecord.count)"
                + " · 损坏 \(verify.corruptFiles.count)"
        } catch {
            lastError = "存储初始化失败：\(error.localizedDescription)"
        }
        setupDevelop()
    }

    deinit {
        developMonitor?.cancel()
        previewTimer?.invalidate()
    }

    func captureOne(using camera: CameraController) async {
        guard let capture = await camera.capturePhoto() else {
            lastError = "拍摄失败（相机未就绪或上一张未完成）"
            return
        }
        save(capture)
    }

    /// 计划 F1 真机验证：约 2 张/秒连拍 100 张，供中途强杀进程使用。
    func burstCapture(using camera: CameraController) async {
        guard !isBursting else { return }
        isBursting = true
        burstDone = 0
        defer { isBursting = false }
        for _ in 0..<100 {
            guard let capture = await camera.capturePhoto() else {
                lastError = "连拍中断：拍摄返回空"
                return
            }
            save(capture)
            burstDone += 1
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func save(_ capture: CapturedPhoto) {
        guard let store else { return }
        do {
            _ = try store.savePhoto(
                data: capture.data,
                orientation: capture.orientation,
                width: capture.width,
                height: capture.height
            )
            savedCount = try store.count()
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
        }
    }

    /// 清空全部验证照片（调试页专用）：连库带文件删目录后重建空库。
    func clearAll() {
        guard let store else { return }
        let dir = store.directory
        do {
            self.store = nil // 释放旧实例，SQLite 句柄随 deinit 关闭
            try FileManager.default.removeItem(at: dir)
            let fresh = try PhotoStore(directory: dir)
            _ = try fresh.recover()
            self.store = fresh
            savedCount = 0
            burstDone = 0
            recoveryText = "已清空全部验证照片"
            lastError = nil
        } catch {
            lastError = "清空失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 计划 F2 Step 3：30fps 滤镜预览

    @Published var previewOn = false
    @Published var previewText = "滤镜预览未开启"
    private(set) var previewRenderer: MetalPreviewRenderer?
    private var previewTimer: Timer?
    private var previewBaseCounts = (graded: 0, drawn: 0)

    /// 开/关滤镜预览（暖阳400；拍摄 EV 已由硬件承载，预览 renderBias=0——与成片共用管线配置语义）。
    func togglePreview(camera: CameraController) {
        if previewOn {
            stopPreview(camera: camera)
            return
        }
        do {
            let renderer = try MetalPreviewRenderer()
            let profile = try Profiles.loadBundled(id: "nuanyang400", bundle: .main)
            guard let url = Bundle.main.url(forResource: "nuanyang400", withExtension: "cube",
                                            subdirectory: "Resources/Films") else {
                lastError = "缺少 nuanyang400.cube 资源"
                return
            }
            let lut = try LUTParser.parse(String(contentsOf: url, encoding: .utf8))
            renderer.setFilm(profile: profile, lut: lut, ev: 0)
            previewRenderer = renderer
            camera.videoFrameHandler = { [weak renderer] pixelBuffer in
                renderer?.grade(pixelBuffer)
            }
            previewBaseCounts = renderer.snapshotCounts()
            previewOn = true
            previewTimer?.invalidate()
            previewTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak renderer] _ in
                Task { @MainActor [weak self, weak renderer] in
                    guard let self, let renderer else { return }
                    let counts = renderer.snapshotCounts()
                    let graded = counts.graded - self.previewBaseCounts.graded
                    let drawn = counts.drawn - self.previewBaseCounts.drawn
                    self.previewText = "滤镜预览（暖阳400）：管线 \(graded) fps · 上屏 \(drawn) fps ｜ 目标 30"
                    self.previewBaseCounts = counts
                }
            }
        } catch {
            lastError = "滤镜预览启动失败：\(error.localizedDescription)"
        }
    }

    func stopPreview(camera: CameraController) {
        previewTimer?.invalidate()
        previewTimer = nil
        camera.videoFrameHandler = nil
        previewRenderer = nil
        previewOn = false
        previewText = "滤镜预览已关闭"
    }

    // MARK: - 计划 F4：冲扫持久化 + 断点续冲验证

    private(set) var rollStore: RollStore?
    private var developRunner: DevelopRunner?
    private var developMonitor: Task<Void, Never>?
    @Published var developText = "冲扫：未执行"
    @Published var isDeveloping = false
    private var recoverLine = ""
    private var lastPumpLine = ""

    /// 初始化冲扫存储：Documents/lab-develop，recover + 自动续跑 queued/running 任务（重启无人值守续冲）。
    private func setupDevelop() {
        guard let store else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("lab-develop", isDirectory: true)
        do {
            let rollStore = try RollStore(directory: dir)
            let report = try rollStore.recover()
            self.rollStore = rollStore
            recoverLine = "冲扫恢复：tmp \(report.removedTmp) · 孤儿成片 \(report.orphanRenders) · 帧重置 \(report.resetFrames)"
            let runner = DevelopRunner(rollStore: rollStore, photoStore: store,
                                       processor: Self.makeDebugProcessor())
            developRunner = runner
            // 读回上一次泵的历史读数（落盘持久化，VM 重建/页面重进不丢证据）
            if let lines = try? String(contentsOf: pumpLogURL, encoding: .utf8)
                .components(separatedBy: .newlines).filter({ !$0.isEmpty }),
               let last = lines.last {
                lastPumpLine = "上次 \(last)"
            }
            Task {
                try? await runner.pump()
                let stats = runner.lastPumpStats
                if stats.rendered > 0 || stats.skipped > 0 {
                    appendPumpLog(rendered: stats.rendered, skipped: stats.skipped, tag: "启动续跑")
                    refreshDevelopText()
                }
            }
            startDevelopMonitor()
            refreshDevelopText()
        } catch {
            lastError = "冲扫存储初始化失败：\(error.localizedDescription)"
        }
    }

    /// F4 真机验证主流程：照片不足 12 张先补拍，然后建卷 12 帧并入队冲扫。
    /// 调试渲染器每帧约 0.7s（留出强杀窗口）；像素正确性归 F2，这里只验证队列恢复。
    func developFlow(using camera: CameraController) async {
        guard !isDeveloping, !isBursting, let store, let rollStore, let developRunner else { return }
        isDeveloping = true
        defer { isDeveloping = false }
        do {
            var photos = try store.allPhotos()
            if photos.count < 12 {
                for _ in photos.count..<12 {
                    guard let capture = await camera.capturePhoto() else {
                        lastError = "补拍中断：拍摄返回空"
                        return
                    }
                    _ = try store.savePhoto(data: capture.data, orientation: capture.orientation,
                                            width: capture.width, height: capture.height)
                    try? await Task.sleep(for: .milliseconds(300))
                }
                photos = try store.allPhotos()
                savedCount = photos.count
            }
            let picked = photos.prefix(12)
            let rollID = try rollStore.insertRoll(
                Roll(name: "F4真机验证", filmID: "nuanyang400", capacity: 12, shotCount: 12)
            )
            for (index, photo) in picked.enumerated() {
                try rollStore.insertFrame(Frame(rollID: rollID, seq: index + 1, photoID: photo.id))
            }
            guard let taskID = try developRunner.enqueueDevelop(rollID: rollID) else {
                lastError = "冲扫入队失败"
                return
            }
            try await developRunner.pump()
            let stats = developRunner.lastPumpStats
            appendPumpLog(rendered: stats.rendered, skipped: stats.skipped, tag: "手动冲扫")
            let task = try rollStore.developTask(taskID)
            lastPumpLine += " · 任务 \(task?.status ?? "?") \(task?.doneCount ?? 0)/\(task?.total ?? 0)"
            refreshDevelopText()
        } catch {
            lastError = "冲扫流程失败：\(error.localizedDescription)"
        }
    }

    private func startDevelopMonitor() {
        developMonitor?.cancel()
        developMonitor = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshDevelopText()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func refreshDevelopText() {
        guard let rollStore else { return }
        var line: String
        if let task = try? rollStore.unfinishedDevelopTasks().first {
            line = "冲扫：任务 #\(task.id ?? -1) \(task.status) \(task.doneCount + task.failedCount)/\(task.total)"
        } else {
            line = "冲扫：无待处理任务"
        }
        if !recoverLine.isEmpty { line += " ｜ \(recoverLine)" }
        if !lastPumpLine.isEmpty { line += " ｜ \(lastPumpLine)" }
        developText = line
    }

    private enum DebugRenderError: Error {
        case thumbnail, encoder
    }

    /// 泵历史读数落盘（lab-develop/pump-history.log）：三轮强杀验证的证据链，页面重建不丢。
    private var pumpLogURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("lab-develop", isDirectory: true)
            .appendingPathComponent("pump-history.log")
    }

    private func appendPumpLog(rendered: Int, skipped: Int, tag: String) {
        let stamp = Date.now.formatted(
            .dateTime.month(.twoDigits).day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        let line = "\(stamp) \(tag)：新渲染 \(rendered) · 跳过已渲染 \(skipped)"
        let entry = line + "\n"
        if let handle = try? FileHandle(forWritingTo: pumpLogURL) {
            handle.seekToEndOfFile()
            handle.write(Data(entry.utf8))
            try? handle.close()
        } else {
            try? entry.write(to: pumpLogURL, atomically: true, encoding: .utf8)
        }
        lastPumpLine = line
    }

    /// F4 调试渲染器：1024px 缩略图重编码 HEIF + 每帧睡 700ms。
    private static func makeDebugProcessor() -> DevelopRunner.Processor {
        return { _, _, data in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1024,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary) else { throw DebugRenderError.thumbnail }
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 1, nil) else {
                throw DebugRenderError.encoder
            }
            CGImageDestinationAddImage(dest, thumb, nil)
            guard CGImageDestinationFinalize(dest) else { throw DebugRenderError.encoder }
            try await Task.sleep(for: .milliseconds(700))
            return RenderOutput(data: out as Data, degraded: false, qcReasons: [])
        }
    }
}

struct LabView: View {
    @StateObject private var lab = LabViewModel()
    @StateObject private var camera = CameraController()
    @State private var showClearConfirm = false
    /// EV 滑杆本地值（计划 F3 真机验证）：拖动即下硬件 setExposureTargetBias。
    @State private var evSlider: Float = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            if lab.previewOn, let renderer = lab.previewRenderer {
                FilteredPreviewView(renderer: renderer)
                    .ignoresSafeArea()
            } else {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
            }

            VStack(spacing: 12) {
                if let error = lab.lastError ?? camera.lastError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }

                Text(lab.statusText)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                // 计划 F3：EV ±3 硬件补偿验证。右值显示硬件实际生效值（设备夹取后回读）。
                HStack(spacing: 10) {
                    Text("EV")
                    Slider(value: $evSlider, in: EVCompensation.sliderRange, step: 0.5)
                        .onChange(of: evSlider) { _, v in
                            Task { await camera.setExposureBias(v) }
                        }
                    Text(String(format: "%+.1f", camera.exposureBias))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
                .font(.footnote)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.horizontal, 24)

                HStack(spacing: 28) {
                    Button(lab.isBursting ? "连拍中 \(lab.burstDone)/100" : "连拍 100 张") {
                        Task { await lab.burstCapture(using: camera) }
                    }
                    .disabled(lab.isBursting)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityIdentifier("lab.burst")

                    Button {
                        Task { await lab.captureOne(using: camera) }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 64, height: 64)
                            Circle().stroke(.gray, lineWidth: 3).frame(width: 70, height: 70)
                        }
                    }
                    .disabled(lab.isBursting)
                    .accessibilityIdentifier("lab.capture")
                }

                // 计划 F2 Step 3：滤镜预览帧率实测（开启后每秒刷新管线/上屏帧数）
                Button(lab.previewOn ? "关闭滤镜预览" : "F2：滤镜预览（暖阳400）") {
                    lab.togglePreview(camera: camera)
                }
                .font(.footnote)
                .disabled(lab.isDeveloping || lab.isBursting)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())

                if lab.previewOn {
                    Text(lab.previewText)
                        .font(.footnote)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.horizontal, 24)
                }

                // 计划 F4：冲扫持久化与断点续冲验证（冲到一半可强杀 App，重开自动续跑）
                Text(lab.developText)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 24)

                Button(lab.isDeveloping ? "冲扫中…" : "F4：建 12 张卷并冲扫") {
                    Task { await lab.developFlow(using: camera) }
                }
                .font(.footnote)
                .disabled(lab.isDeveloping || lab.isBursting)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())

                Button("清空验证照片", role: .destructive) {
                    showClearConfirm = true
                }
                .font(.footnote)
                .disabled(lab.isBursting || lab.savedCount == 0)
                .confirmationDialog(
                    "删除本页拍摄的全部验证照片？",
                    isPresented: $showClearConfirm,
                    titleVisibility: .visible
                ) {
                    Button("全部删除", role: .destructive) { lab.clearAll() }
                    Button("取消", role: .cancel) {}
                }
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("settings.lab")
        .task {
            await camera.configureIfNeeded()
            camera.start()
        }
        .onDisappear {
            if lab.previewOn { lab.stopPreview(camera: camera) }
            camera.stop()
        }
    }
}

#Preview {
    NavigationStack {
        LabView()
    }
}
