//
//  NormalCameraView.swift
//  IFC Cam
//
//  普通模式拍摄页（§3.1）：顶栏（闪光灯/实况/半格）→ 取景器 → 底栏三段
//  （相册缩略图 / 快门 / 胶片模拟入口）。非破坏性存储：原图 + 滤镜参数（决策 #8）。
//  半格同格选择页待专项；此处为可点通的骨架：
//  快门经 F1 PhotoStore 可靠保存原图与胶片 ID，提交成功后更新左下缩略图。
//

import AVKit
import SwiftUI

struct NormalCameraView: View {
    private enum FlashMode: String {
        case auto, on, off
    }

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @StateObject private var camera = CameraController()
    @State private var flash: FlashMode = .auto
    @State private var liveOn = false       // 实况（决策 #2：约 3 秒配对视频 + 静态帧）
    @State private var halfOn = false       // 半格·随拍随记占位（同格选择页待专项，§3.1）
    @State private var filmSim: FilmStock?
    @State private var previewRenderer: MetalPreviewRenderer?
    @State private var previewError: String?
    #if DEBUG
    @State private var fpsReport: String?
    #endif
    @State private var showSimPicker = false
    @State private var savedPulse = false
    @State private var isCapturing = false
    @State private var captureError: String?
    /// 定位被拒中文引导（2026-10-22 接真阻塞项）：照片落盘后若无位置且因系统拒绝，给出去设置引导。
    @State private var locationDeniedHint = false
    /// 本次拍摄会话内用户已知晓，不再重复提示。
    @State private var locationHintDismissed = false
    @Environment(\.openURL) private var openURL
    /// 捏合缩放起始倍数（手势周期内保持，结束后清空）。
    @State private var pinchStartZoom: Double?
    /// 拍摄定位（决策 #22 / 2026-10-20 修订：进入拍摄读一次，拒绝不阻断）。
    @State private var locationCenter: LocationCenter?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            bottomBar
        }
        .background(Color(.systemBackground))
        // Camera Control / Action Button（iOS 18+ SwiftUI 修饰符，低版本自动无操作）。
        // 滑动调焦由 iOS 18 AVCaptureSystemZoomSlider 在会话层承载（见 CameraController）。
        .ifcOnCameraCapture { Task { await shoot() } }
        .navigationTitle("home.modeNormal")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("camera.filmSim", isPresented: $showSimPicker, titleVisibility: .visible) {
            Button("camera.noFilter") { selectFilm(nil) }
            ForEach(FilmStock.allStocks) { stock in
                Button(stock.displayName) { selectFilm(stock) }
            }
            Button("common.cancel", role: .cancel) {}
        }
        .task {
            if locationCenter == nil {
                locationCenter = LocationCenter(
                    provider: CoreLocationProvider(),
                    recordLocation: { settings.recordLocation }
                )
            }
            await camera.configureIfNeeded()
            camera.start()
            // 进入拍摄读一次位置（开关关闭/拒绝授权都只是本张无位置，不阻断）
            await locationCenter?.prepareForShooting()
        }
        .onDisappear {
            camera.videoFrameHandler = nil
            camera.stop()
        }
        #if DEBUG
        .task(id: filmSim?.id) { await measurePreviewFor60Seconds() }
        #endif
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack {
            Button { cycleFlash() } label: {
                Label(flashTitle, systemImage: flashIcon)
                    .labelStyle(.iconOnly)
            }
            Spacer()
            Toggle(isOn: $liveOn) {
                Text("camera.live")
            }
            .toggleStyle(.button)
            .fixedSize()
            Spacer()
            Toggle(isOn: $halfOn) {
                Text("camera.half")
            }
            .toggleStyle(.button)
            .fixedSize()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var flashTitle: LocalizedStringKey {
        switch flash {
        case .auto: "camera.flashAuto"
        case .on: "camera.flashOn"
        case .off: "camera.flashOff"
        }
    }

    private var flashIcon: String {
        switch flash {
        case .auto: "bolt.badge.automatic"
        case .on: "bolt.fill"
        case .off: "bolt.slash"
        }
    }

    private func cycleFlash() {
        switch flash {
        case .auto: flash = .on
        case .on: flash = .off
        case .off: flash = .auto
        }
    }

    // MARK: - 取景器（对焦/EV 手势与变焦刻度待专项）

    private var viewfinder: some View {
        ZStack {
            Group {
                if let previewRenderer {
                    FilteredPreviewView(renderer: previewRenderer)
                } else {
                    CameraPreview(session: camera.session)
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if let error = captureError ?? previewError ?? camera.lastError ?? library.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
            }
            // 定位被拒中文引导：本张无位置但不阻断拍摄；去设置 / 知道了（会话内不再提示）
            if locationDeniedHint && !locationHintDismissed {
                VStack(spacing: 6) {
                    Text("camera.locationDeniedHint")
                        .font(.caption)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 16) {
                        Button("common.openSettings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        }
                        Button {
                            locationHintDismissed = true
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("common.cancel")
                    }
                    .font(.caption.weight(.medium))
                }
                .padding(10)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 44)
                .accessibilityIdentifier("camera.locationDeniedHint")
            }
            if let filmSim {
                Text(filmSim.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: .capsule)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            #if DEBUG
            if let fpsReport {
                Text(fpsReport)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            #endif
            // 变焦档位胶囊（D3）：机型切换点直点；单摄机（无切换点）不显示，仅双指缩放。
            if let capability = camera.zoomCapability, capability.switchOverFactors.count > 1 {
                HStack(spacing: 8) {
                    ForEach(capability.switchOverFactors, id: \.self) { factor in
                        Button {
                            Task { await camera.setZoom(factor) }
                        } label: {
                            Text(Self.zoomLabel(factor))
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    isCurrentZoom(factor)
                                        ? Color.accentColor.opacity(0.9)
                                        : Color.black.opacity(0.45),
                                    in: .capsule
                                )
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel("camera.zoom")
                        .accessibilityValue(Self.zoomLabel(factor))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        // 双指连续缩放：以手势起点倍数为基准累积，实时夹取到能力范围。
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    if pinchStartZoom == nil { pinchStartZoom = camera.zoomFactor }
                    let target = (pinchStartZoom ?? 1) * value.magnification
                    Task { await camera.setZoom(target) }
                }
                .onEnded { _ in
                    pinchStartZoom = nil
                }
        )
    }

    /// 焦段显示：1 → "1×"，0.5 → "0.5×"。
    static func zoomLabel(_ factor: Double) -> String {
        let rounded = (factor * 100).rounded() / 100
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(rounded))×"
        }
        return "\(rounded)×"
    }

    private func isCurrentZoom(_ factor: Double) -> Bool {
        abs(camera.zoomFactor - factor) < 0.05
    }

    private func selectFilm(_ stock: FilmStock?) {
        if let stock {
            do {
                let configuration = try FilmPreviewConfiguration.load(for: stock)
                let renderer = try MetalPreviewRenderer()
                if let configuration { renderer.setConfiguration(configuration) }
                camera.videoFrameHandler = { [weak renderer] pixelBuffer in
                    renderer?.grade(pixelBuffer)
                }
                previewRenderer = renderer
                filmSim = stock
                previewError = nil
            } catch {
                previewError = error.localizedDescription
            }
        } else {
            camera.videoFrameHandler = nil
            previewRenderer = nil
            filmSim = nil
            previewError = nil
        }
    }

    #if DEBUG
    /// MTKView 自带 display link 驱动 draw；按帧计数连续采样 60 秒。
    /// 1% low 定义为 60 个一秒窗口中最慢 1% 的平均 FPS（向上取整）。
    private func measurePreviewFor60Seconds() async {
        fpsReport = nil
        guard let renderer = previewRenderer, let id = filmSim?.id else { return }
        while renderer.snapshotCounts().graded == 0 || renderer.snapshotCounts().drawn == 0 {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        // 让会话、Metal 管线和 drawable 先稳定，再开始连续 60 秒计时。
        try? await Task.sleep(for: .seconds(2))
        if Task.isCancelled { return }
        let started = Date()
        var previousTime = started
        var previous = renderer.snapshotCounts()
        let baseline = previous
        var drawnSamples: [Double] = []
        var gradedSamples: [Double] = []
        for second in 1...60 {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            let now = Date()
            let counts = renderer.snapshotCounts()
            let elapsed = max(now.timeIntervalSince(previousTime), 0.001)
            drawnSamples.append(Double(counts.drawn - previous.drawn) / elapsed)
            gradedSamples.append(Double(counts.graded - previous.graded) / elapsed)
            fpsReport = "\(id) \(second)/60s · GPU \(Int(gradedSamples.last ?? 0)) · 画面 \(Int(drawnSamples.last ?? 0)) fps"
            previous = counts
            previousTime = now
        }
        let duration = max(Date().timeIntervalSince(started), 0.001)
        let lowCount = max(1, Int(ceil(Double(drawnSamples.count) * 0.01)))
        let low = drawnSamples.sorted().prefix(lowCount).reduce(0, +) / Double(lowCount)
        let graded = Double(previous.graded - baseline.graded) / duration
        let drawn = Double(previous.drawn - baseline.drawn) / duration
        let report = String(format: "%@ 60s · 画面均值 %.1f / 1%%低帧 %.1f · GPU %.1f fps", id, drawn, low, graded)
        fpsReport = report
        print("[F2 Preview] \(report); elapsed=\(duration)s")
    }
    #endif

    // MARK: - 底栏（左：相册缩略图 / 中：快门 / 右：胶片模拟入口）

    private var bottomBar: some View {
        HStack {
            NavigationLink(value: AppRoute.gallery) {
                Group {
                    if let record = library.photos.first {
                        NormalPhotoImage(record: record, maxPixelSize: 160)
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.tertiarySystemFill))
                            .overlay { Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary) }
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(width: 64)
            .accessibilityIdentifier("camera.galleryLink")

            Spacer()

            Button { Task { await shoot() } } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.primary, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(savedPulse ? Color.accentColor : Color.primary)
                        .frame(width: 56, height: 56)
                }
            }
            .accessibilityLabel("camera.shutter")
            .accessibilityIdentifier("camera.shutter")
            .disabled(isCapturing || library.errorMessage != nil)

            Spacer()

            Button { showSimPicker = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "camera.filters")
                        .font(.title2)
                    Text("camera.filmSim")
                        .font(.caption2)
                }
                .frame(width: 64)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func shoot() async {
        guard !isCapturing else { return }
        isCapturing = true
        captureError = nil
        let selectedFilmID = filmSim?.id
        defer { isCapturing = false }
        guard let captured = await camera.capturePhoto(livePhoto: liveOn) else {
            captureError = String(localized: "camera.captureNotReady")
            return
        }
        do {
            try await library.save(captured, filmSimID: selectedFilmID, location: locationCenter?.lastFix)
        } catch {
            captureError = String(localized: "camera.saveFailed")
            print("[NormalCameraView] save failed: \(error)")
            return
        }
        // 定位被拒中文引导：本张无位置（记录开启但系统拒绝授权）时提示；授权恢复后自动消失
        locationDeniedHint = settings.recordLocation && (locationCenter?.authorizationDenied ?? false)
        withAnimation(.easeInOut(duration: 0.25)) {
            savedPulse = true
        } completion: {
            savedPulse = false
        }
    }
}

#Preview {
    NavigationStack {
        NormalCameraView()
    }
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}


// MARK: - Camera Control 可用性包装

extension View {
    /// Camera Control / Action Button 按下抬起触发（iOS 18+ onCameraCaptureEvent）；
    /// iOS 17.x 无此修饰符，返回原视图（变焦/快门界面路径不受影响）。
    @ViewBuilder
    func ifcOnCameraCapture(perform action: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onCameraCaptureEvent { event in
                guard event.phase == .ended else { return }
                action()
            }
        } else {
            self
        }
    }
}
