//
//  NormalCameraView.swift
//  IFC Cam
//
//  普通模式拍摄页（§3.1）：顶栏（闪光灯 / 胶片名 / 实况）→ 取景器（分组变焦胶囊 + 捏合吸附）
//  → 画幅选择（135画幅 / 半格相机，互斥）→ 底栏三段（相册缩略图 / 快门 / 胶片罐入口）。
//  非破坏性存储：原图 + 滤镜参数（决策 #8）。
//  半格·随拍随记：开半格拍完第一张 → push 同格选择页（TwinNoteView）；
//  胶片模拟 / 实况 / 画幅选择持久化（对齐 Web localStorage：normal.film/live/halfMode）。
//

import AVKit
import Photos
import SwiftUI

struct NormalCameraView: View {
    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @StateObject private var camera = CameraController()
    @State private var flash: CameraFlashMode = .auto
    @State private var filmSim: FilmStock?
    @State private var previewRenderer: MetalPreviewRenderer?
    @State private var previewError: String?
    #if DEBUG
    @State private var fpsReport: String?
    #endif
    @State private var showSimPicker = false
    /// 在弹层关闭后才装配所选胶片，避免选择期间启动滤镜渲染。
    @State private var pendingFilmSelection: FilmStock?
    /// 区分取消弹层与明确选择 nil（无滤镜）。
    @State private var hasPendingFilmSelection = false
    @State private var savedPulse = false
    @State private var isCapturing = false
    @State private var captureError: String?
    /// 定位被拒中文引导（2026-10-22 接真阻塞项）：照片落盘后若无位置且因系统拒绝，给出去设置引导。
    @State private var locationDeniedHint = false
    /// 本次拍摄会话内用户已知晓，不再重复提示。
    @State private var locationHintDismissed = false
    @Environment(\.openURL) private var openURL
    /// 捏合缩放手势状态：起始倍数与本手势最新倍数（松手吸附以本地值为准，不等 KVO 回写）。
    @State private var pinchStartZoom: Double?
    @State private var pinchCurrentZoom: Double = 1
    /// 焦段读数短暂显示（Web：胶囊点按后显示 1.2 秒；捏合期间常显）。
    @State private var zoomReadoutVisible = false
    @State private var zoomReadoutHideTask: Task<Void, Never>?
    /// 拍摄定位（决策 #22 / 2026-10-20 修订：进入拍摄读一次，拒绝不阻断）。
    @State private var locationCenter: LocationCenter?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            formatSelector
            bottomBar
        }
        .background(HomePalette.background)
        .tint(Color.primary)
        // Camera Control / Action Button（iOS 18+ SwiftUI 修饰符，低版本自动无操作）。
        // 机身 Camera Control 分别提供变焦与明确的前后摄选项。
        .ifcOnCameraCapture { tapShutter() }
        .navigationTitle("home.modeNormal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HomePalette.background, for: .navigationBar)
        .sheet(isPresented: $showSimPicker, onDismiss: finishSimSelection) {
            FilmSimSheet(selectedID: filmSim?.id) { stock in
                pendingFilmSelection = stock
                hasPendingFilmSelection = true
            }
        }
        .task {
            camera.hapticsEnabled = settings.haptics
            camera.setLivePhotoCaptureEnabled(settings.normalLiveOn)
            if locationCenter == nil {
                locationCenter = LocationCenter(
                    provider: CoreLocationProvider(),
                    recordLocation: { settings.recordLocation }
                )
            }
            restoreFilmSelection()
            await camera.configureIfNeeded()
            camera.start()
            // 进入拍摄读一次位置（开关关闭/拒绝授权都只是本张无位置，不阻断）
            await locationCenter?.prepareForShooting()
        }
        .onChange(of: settings.haptics) { _, enabled in
            camera.hapticsEnabled = enabled
        }
        .onChange(of: settings.normalLiveOn) { _, enabled in
            camera.setLivePhotoCaptureEnabled(enabled)
        }
        .onDisappear {
            camera.videoFrameHandler = nil
            camera.stop()
            if router.path.isEmpty { router.pendingTwinPhotoID = nil }
        }
        #if DEBUG
        .task(id: filmSim?.id) { await measurePreviewFor60Seconds() }
        #endif
    }

    /// 胶片选择恢复（持久化对齐 Web normal.film）与页面重现时的预览回调重挂
    /// （onDisappear 摘下 handler；从半格同格页返回时同一视图状态重挂即可）。
    private func restoreFilmSelection() {
        if let current = filmSim {
            if previewRenderer == nil {
                selectFilm(current)
            } else {
                attachPreviewHandler()
            }
        } else if let savedID = settings.normalFilmSimID,
                  let stock = FilmStock.allStocks.first(where: { $0.id == savedID }) {
            selectFilm(stock)
        }
    }

    private func attachPreviewHandler() {
        camera.videoFrameHandler = { [weak previewRenderer] pixelBuffer in
            previewRenderer?.grade(pixelBuffer)
        }
    }

    // MARK: - 顶栏（闪光灯 / 胶片名 / 实况；画幅选择已移至取景器下方，2026-10-20 修订 1）

    private var topBar: some View {
        HStack {
            Button { flash = flash.next } label: {
                Label(flashTitle, systemImage: flash.symbolName)
                    .labelStyle(.iconOnly)
                    .frame(width: 34, height: 34)
                    .background(CameraGlassBackground(Circle()))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            // 胶片名（选中模拟时显示）：顶栏居中，不压取景器（2026-10-26 真机反馈）
            if let filmSim {
                Text(filmSim.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(CameraGlassBackground(Capsule()))
            }
            Spacer()
            if camera.canSwitchCamera {
                CameraPositionSwitchButton(iconColor: .primary, scrimColor: .clear) {
                    Task { await camera.switchCamera() }
                }
                .disabled(camera.isSwitchingCamera || isCapturing)
            }
            if filmSim == nil {
            Button {
                settings.normalLiveOn.toggle()
            } label: {
                // 直接使用 Apple 的 Live Photo 系统符号，不复制/改造截图图形。
                // https://developer.apple.com/design/human-interface-guidelines/sf-symbols
                Image(systemName: settings.normalLiveOn ? "livephoto" : "livephoto.slash")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(settings.normalLiveOn ? Color.primary : Color.secondary)
                    .frame(width: 34, height: 34)
                    .background(CameraGlassBackground(Circle(), emphasized: settings.normalLiveOn))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("camera.live")
            .accessibilityIdentifier("camera.liveToggle")
            .accessibilityAddTraits(settings.normalLiveOn ? .isSelected : [])
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var flashTitle: LocalizedStringKey {
        switch flash {
        case .auto: "camera.flashAuto"
        case .on: "camera.flashOn"
        case .off: "camera.flashOff"
        }
    }

    // MARK: - 画幅选择（135画幅 / 半格相机互斥，取景器下方；§3.1 + 2026-10-20 修订 1）

    private var formatSelector: some View {
        CameraFormatSwitch(selection: formatBinding)
    }

    private var formatBinding: Binding<FilmFormat> {
        Binding(
            get: { settings.normalHalfMode ? .twin : .full },
            set: { settings.normalHalfMode = $0 == .twin }
        )
    }

    // MARK: - 取景器（变焦分组胶囊 + 焦段读数 + 双指捏合吸附，决策 D3/#18）

    private var viewfinder: some View {
        ZStack {
            ZStack {
                CameraPreview(
                    session: camera.session,
                    isMirrored: camera.cameraPosition == .front
                )
                    .opacity(previewRenderer == nil || showSimPicker ? 1 : 0)
                if let previewRenderer, !showSimPicker {
                    FilteredPreviewView(renderer: previewRenderer)
                        .scaleEffect(x: camera.cameraPosition == .front ? -1 : 1, y: 1)
                }
            }
            .aspectRatio(0.73, contentMode: .fit)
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
            // 胶片名已上移至顶栏（2026-10-26 真机反馈：原位置压取景器）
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
            // 紧凑变焦区：平时只显示焦段，读数仅在切换/捏合时出现。
            if let capability = camera.zoomCapability, !camera.isSystemControlPresented {
                VStack(spacing: 2) {
                    if zoomReadoutVisible { zoomReadout(capability) }
                    if capability.allAnchors.count > 1 {
                        zoomPills(capability)
                    }
                }
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        // 双指连续缩放：以手势起点倍数为基准累积；松手 ±4% 相对容差吸附最近锚点。
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    if pinchStartZoom == nil { pinchStartZoom = camera.zoomFactor }
                    zoomReadoutHideTask?.cancel()
                    zoomReadoutVisible = true
                    let target = (pinchStartZoom ?? 1) * value.magnification
                    pinchCurrentZoom = camera.zoomCapability?.clamp(target) ?? target
                    Task { await camera.setZoom(target) }
                }
                .onEnded { _ in
                    pinchStartZoom = nil
                    zoomReadoutVisible = false
                    // 松手吸附（Web snapIfNear）：吸到最近锚点并轻震
                    if let capability = camera.zoomCapability,
                       let snapped = capability.snappedAnchor(for: pinchCurrentZoom) {
                        zoomHaptic()
                        Task { await camera.setZoom(snapped) }
                    }
                }
        )
    }

    /// 焦段读数：吸附档显示标称 mm（13/24/48/100/200…），否则按 24mm 等效换算（Web eqMm）。
    private func zoomReadout(_ capability: ZoomCapability) -> some View {
        let zoom = camera.zoomFactor
        let mm = ZoomCapability.focalMM(for: capability.snappedAnchor(for: zoom) ?? zoom)
        return Text("\(mm)mm")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(.black.opacity(0.5), in: .capsule)
            .accessibilityHidden(true)
    }

    /// 参考图的三张独立焦段卡：组内仍按现有规则循环。
    private func zoomPills(_ capability: ZoomCapability) -> some View {
        CameraZoomGroups(capability: capability, currentZoom: camera.zoomFactor,
                         identifierPrefix: "camera.zoom") { group in
            tapZoomGroup(group, in: capability)
        }
    }

    /// 胶囊点按（Web 规则）：未激活 → 组内首焦段；已激活且多焦段 → 组内循环。
    private func tapZoomGroup(_ group: ZoomGroup, in capability: ZoomCapability) {
        guard let target = capability.nextInGroup(groupID: group.id,
                                                  currentZoom: camera.zoomFactor) else { return }
        zoomHaptic()
        showReadoutBriefly()
        Task { await camera.setZoom(target) }
    }

    /// 胶囊点按后读数显示 1.2 秒（Web setZoom(readout: true) + 1200ms 定时隐藏）。
    private func showReadoutBriefly() {
        zoomReadoutHideTask?.cancel()
        zoomReadoutVisible = true
        zoomReadoutHideTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            zoomReadoutVisible = false
        }
    }

    /// 吸附/切档轻震（Web navigator.vibrate(8) 的 iPhone 手感对应）。
    private func zoomHaptic() {
        IFCHaptics.light(enabled: settings.haptics)
    }

    private func selectFilm(_ stock: FilmStock?, userInitiated: Bool = false) {
        if let stock {
            do {
                let configuration = try FilmPreviewConfiguration.load(for: stock)
                let renderer = try previewRenderer ?? MetalPreviewRenderer()
                if let configuration { renderer.setConfiguration(configuration) }
                previewRenderer = renderer
                attachPreviewHandler()
                filmSim = stock
                // Live Photo is available only without a loaded film simulation.
                settings.normalLiveOn = false
                previewError = nil
                settings.normalFilmSimID = stock.id
                if userInitiated { IFCHaptics.selection(enabled: settings.haptics) }
            } catch {
                previewError = error.localizedDescription
                if previewRenderer != nil { attachPreviewHandler() }
            }
        } else {
            camera.videoFrameHandler = nil
            previewRenderer = nil
            filmSim = nil
            previewError = nil
            settings.normalFilmSimID = nil
            if userInitiated { IFCHaptics.selection(enabled: settings.haptics) }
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

    // MARK: - 底栏（左：相册缩略图 / 中：快门 / 右：胶片罐入口）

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
            .buttonStyle(.plain)
            .frame(width: 64)
            .accessibilityIdentifier("camera.galleryLink")

            Spacer()

            Button(action: tapShutter) {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(.white.opacity(savedPulse ? 0.72 : 1))
                        .frame(width: 56, height: 56)
                }
                .background(CameraGlassBackground(Circle()))
                .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("camera.shutter")
            .accessibilityValue(savedPulse ? Text("camera.shutterPressed") : Text(""))
            .accessibilityIdentifier("camera.shutter")
            .disabled(isCapturing || library.errorMessage != nil)

            Spacer()

            Button { openSimSheet() } label: {
                VStack(spacing: 3) {
                    if let filmSim {
                        FilmCanView(stock: filmSim, width: 26)
                    } else {
                        BlankFilmCanView(width: 26)
                    }
                    Text("camera.filmSim")
                        .font(.caption2)
                }
                .foregroundStyle(.primary)
                .frame(width: 64)
            }
            .accessibilityLabel(filmSim.map { Text("camera.filmSim") + Text(" · ") + Text($0.displayName) } ?? Text("camera.filmSim"))
            .accessibilityIdentifier("camera.filmSimButton")
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    /// 选择期间停止当前 GPU 预览；无需抓帧或逐卷生成试片。
    private func openSimSheet() {
        pendingFilmSelection = nil
        hasPendingFilmSelection = false
        camera.videoFrameHandler = nil
        showSimPicker = true
    }

    private func finishSimSelection() {
        if hasPendingFilmSelection {
            selectFilm(pendingFilmSelection, userInitiated: true)
        } else if previewRenderer != nil {
            attachPreviewHandler()
        }
        pendingFilmSelection = nil
        hasPendingFilmSelection = false
    }

    private func tapShutter() {
        guard !isCapturing, library.errorMessage == nil else { return }
        isCapturing = true
        Task {
            await FilmShutterSequence.perform(feedback: {
                withAnimation(.easeInOut(duration: 0.12)) {
                    savedPulse = true
                }
                IFCHaptics.light(enabled: settings.haptics)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    savedPulse = false
                }
            }, capture: {
                await shoot()
            })
        }
    }

    private func shoot() async {
        captureError = nil
        let startedAt = Date()
        let selectedFilmID = filmSim?.id
        let pendingTwin = router.pendingTwinPhotoID
        let halfMode = settings.normalHalfMode || pendingTwin != nil
        defer { isCapturing = false }
        guard let captured = await camera.capturePhoto(livePhoto: settings.normalLiveOn && filmSim == nil,
                                                       flashMode: flash) else {
            captureError = String(localized: "camera.captureNotReady")
            return
        }
        let capturedAt = Date()
        // 半格·随拍随记（§3.1）：第一张保存即生成同格分组 ID，进入同格选择页。
        let firstTwin = pendingTwin.flatMap { id in library.photos.first { $0.id == id } }
        if pendingTwin != nil && firstTwin == nil {
            router.pendingTwinPhotoID = nil
            captureError = String(localized: "camera.saveFailed")
            return
        }
        let groupID = firstTwin?.halfframeGroupID ?? (halfMode ? UUID().uuidString : nil)
        let record: PhotoRecord
        do {
            if let firstTwin, firstTwin.halfframeGroupID == nil, let groupID {
                try await library.assignHalfframeGroup(photoID: firstTwin.id, groupID: groupID)
            }
            record = try await library.save(captured, filmSimID: firstTwin?.filmSimID ?? selectedFilmID,
                                            location: locationCenter?.lastFix,
                                            halfframeGroupID: groupID)
        } catch {
            captureError = String(localized: "camera.saveFailed")
            print("[NormalCameraView] save failed: \(error)")
            return
        }
        if settings.saveToSystem {
            Task {
                do {
                    let cleanData = await Task.detached(priority: .utility) {
                        PhotoGeotag.strippingLocation(from: captured.data)
                    }.value
                    guard let clean = cleanData,
                          PhotoGeotag.gpsDictionary(in: clean) == nil else {
                        throw PhotoGeotagError.destinationFailed
                    }
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard status == .authorized else { throw NormalSystemSaveError.permissionDenied }
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, data: clean, options: nil)
                    }
                } catch {
                    captureError = "\(String(localized: "camera.systemSaveFailed")) \(error.localizedDescription)"
                }
            }
        }
        #if DEBUG
        let savedAt = Date()
        print(String(format: "[NormalCameraView] capture %.3fs, save %.3fs, total %.3fs",
                     capturedAt.timeIntervalSince(startedAt),
                     savedAt.timeIntervalSince(capturedAt),
                     savedAt.timeIntervalSince(startedAt)))
        #endif
        // 预热缩略图缓存（360 图库格 + 720 同格页）：后台跑调色管线，
        // 进同格页/图库时直接命中缓存，不再等首屏整条管线渲染。
        Task(priority: .utility) {
            _ = try? await library.renderedImageData(for: record, maxPixelSize: 360)
            _ = try? await library.renderedImageData(for: record, maxPixelSize: 720)
        }
        // 定位被拒中文引导：本张无位置（记录开启但系统拒绝授权）时提示；授权恢复后自动消失
        locationDeniedHint = settings.recordLocation && (locationCenter?.authorizationDenied ?? false)
        if let firstTwin {
            router.pendingTwinPhotoID = nil
            router.path.append(AppRoute.normalTwin(photoID: firstTwin.id))
        } else if halfMode {
            router.path.append(AppRoute.normalTwin(photoID: record.id))
        }
    }
}

private enum NormalSystemSaveError: LocalizedError {
    case permissionDenied
    var errorDescription: String? { String(localized: "camera.systemAddPermission") }
}

/// 空白罐占位（Web createCan {blank:true} 对应）：未选胶卷时的中性罐轮廓。
struct BlankFilmCanView: View {
    let width: CGFloat

    var body: some View {
        let height = width * FilmCanView.aspect
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: width * 0.08)
                .fill(Color(.systemGray4))
                .frame(width: width * 0.22, height: height * 0.07)
            RoundedRectangle(cornerRadius: width * 0.035)
                .fill(Color(.systemGray5))
                .overlay {
                    RoundedRectangle(cornerRadius: width * 0.035)
                        .strokeBorder(Color(.systemGray3),
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
                .frame(width: width * 0.96, height: height * 0.86)
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// 三张独立毛玻璃焦段卡，结构对应参考图；颜色遵循 IFC Cam 白色相机 UI。
struct CameraZoomGroups: View {
    let capability: ZoomCapability
    let currentZoom: Double
    let identifierPrefix: String
    let onTap: (ZoomGroup) -> Void

    private var selected: Double? { capability.snappedAnchor(for: currentZoom) }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(capability.groups) { group in
                let active = selected.map { group.anchors.contains($0) } == true
                Button { onTap(group) } label: {
                    HStack(spacing: 6) {
                        ForEach(group.anchors, id: \.self) { anchor in
                            Text("\(ZoomCapability.focalMM(for: anchor))")
                                .font(.system(size: 12, weight: selected == anchor ? .bold : .medium)
                                    .monospacedDigit())
                                .foregroundStyle(Color.white.opacity(selected == anchor ? 1 : 0.72))
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(minWidth: group.anchors.count == 1 ? 44 : 64, minHeight: 30)
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(Color.black.opacity(0.42), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.white.opacity(active ? 0.26 : 0.11), lineWidth: 0.7)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(groupLabel(group.id))
                .accessibilityValue("\(ZoomCapability.focalMM(for: selected ?? currentZoom))mm")
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("\(identifierPrefix).\(group.id)")
            }
        }
    }

    private func groupLabel(_ id: String) -> LocalizedStringKey {
        switch id {
        case "wide": "camera.zoomWide"
        case "tele": "camera.zoomTele"
        default: "camera.zoomStandard"
        }
    }
}

#Preview {
    NavigationStack {
        NormalCameraView()
    }
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
    .environment(AppRouter())
}
