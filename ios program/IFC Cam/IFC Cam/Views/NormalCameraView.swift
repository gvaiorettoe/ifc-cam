//
//  NormalCameraView.swift
//  IFC Cam
//
//  普通模式拍摄页（§3.1）：顶栏（闪光灯/实况）→ 取景器（分组变焦胶囊 + 捏合吸附）
//  → 画幅选择（135画幅 / 半格相机，互斥）→ 底栏三段（相册缩略图 / 快门 / 胶片罐入口）。
//  非破坏性存储：原图 + 滤镜参数（决策 #8）。
//  半格·随拍随记：开半格拍完第一张 → push 同格选择页（TwinNoteView）；
//  胶片模拟 / 实况 / 画幅选择持久化（对齐 Web localStorage：normal.film/live/halfMode）。
//

import AVKit
import SwiftUI

struct NormalCameraView: View {
    private enum FlashMode: String {
        case auto, on, off
    }

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @StateObject private var camera = CameraController()
    @State private var flash: FlashMode = .auto
    @State private var filmSim: FilmStock?
    @State private var previewRenderer: MetalPreviewRenderer?
    @State private var previewError: String?
    #if DEBUG
    @State private var fpsReport: String?
    #endif
    @State private var showSimPicker = false
    /// 在弹层关闭后才装配所选胶片，避免选择期间启动滤镜渲染。
    @State private var pendingFilmSelection: FilmStock?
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
        .background(Color(.systemBackground))
        // Camera Control / Action Button（iOS 18+ SwiftUI 修饰符，低版本自动无操作）。
        // 滑动调焦由 iOS 18 AVCaptureSystemZoomSlider 在会话层承载（见 CameraController）。
        .ifcOnCameraCapture { Task { await shoot() } }
        .navigationTitle("home.modeNormal")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSimPicker, onDismiss: finishSimSelection) {
            FilmSimSheet(selectedID: filmSim?.id) { stock in
                pendingFilmSelection = stock
            }
        }
        .task {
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

    // MARK: - 顶栏（闪光灯 / 实况；画幅选择已移至取景器下方，2026-10-20 修订 1）

    private var topBar: some View {
        HStack {
            Button { cycleFlash() } label: {
                Label(flashTitle, systemImage: flashIcon)
                    .labelStyle(.iconOnly)
            }
            Spacer()
            // 实况开关（右上角）：紧凑小尺寸（2026-10-26 真机反馈「设置太大」）
            Toggle(isOn: Binding(
                get: { settings.normalLiveOn },
                set: { settings.normalLiveOn = $0 }
            )) {
                Text("camera.live")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .font(.caption)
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

    // MARK: - 画幅选择（135画幅 / 半格相机互斥，取景器下方；§3.1 + 2026-10-20 修订 1）

    private var formatSelector: some View {
        HStack(spacing: 5) {
            formatButton(title: "camera.modeFull", selected: !settings.normalHalfMode) {
                settings.normalHalfMode = false
            }
            formatButton(title: "camera.modeTwin", selected: settings.normalHalfMode) {
                settings.normalHalfMode = true
            }
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("camera.formatSelector")
    }

    private func formatButton(title: LocalizedStringKey, selected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .background(selected ? Color.accentColor.opacity(0.16) : Color.clear, in: .capsule)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 取景器（变焦分组胶囊 + 焦段读数 + 双指捏合吸附，决策 D3/#18）

    private var viewfinder: some View {
        ZStack {
            Group {
                if let previewRenderer, !showSimPicker {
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
            // 紧凑变焦区：平时只显示焦段，读数仅在切换/捏合时出现。
            if let capability = camera.zoomCapability {
                VStack(spacing: 2) {
                    if zoomReadoutVisible { zoomReadout(capability) }
                    if capability.allAnchors.count > 1 {
                        zoomPills(capability)
                    }
                }
                .padding(.bottom, 16)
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
        guard settings.haptics else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func selectFilm(_ stock: FilmStock?) {
        if let stock {
            do {
                let configuration = try FilmPreviewConfiguration.load(for: stock)
                let renderer = try previewRenderer ?? MetalPreviewRenderer()
                if let configuration { renderer.setConfiguration(configuration) }
                previewRenderer = renderer
                attachPreviewHandler()
                filmSim = stock
                previewError = nil
                settings.normalFilmSimID = stock.id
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
        camera.videoFrameHandler = nil
        showSimPicker = true
    }

    private func finishSimSelection() {
        if let stock = pendingFilmSelection {
            selectFilm(stock)
        } else if previewRenderer != nil {
            attachPreviewHandler()
        }
        pendingFilmSelection = nil
    }

    private func shoot() async {
        guard !isCapturing else { return }
        isCapturing = true
        captureError = nil
        let selectedFilmID = filmSim?.id
        let pendingTwin = router.pendingTwinPhotoID
        let halfMode = settings.normalHalfMode || pendingTwin != nil
        defer { isCapturing = false }
        guard let captured = await camera.capturePhoto(livePhoto: settings.normalLiveOn) else {
            captureError = String(localized: "camera.captureNotReady")
            return
        }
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
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                savedPulse = true
            } completion: {
                savedPulse = false
            }
        }
    }
}

/// 空白罐占位（Web createCan {blank:true} 对应）：未选胶卷时的中性罐轮廓。
private struct BlankFilmCanView: View {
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

/// 三张独立毛玻璃焦段卡（2026-10-26 真机反馈：单层毛玻璃 + 圆形，去掉胶囊双层底）。
struct CameraZoomGroups: View {
    let capability: ZoomCapability
    let currentZoom: Double
    let identifierPrefix: String
    let onTap: (ZoomGroup) -> Void

    private var selected: Double? { capability.snappedAnchor(for: currentZoom) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(capability.groups) { group in
                let active = selected.map { group.anchors.contains($0) } == true
                Button { onTap(group) } label: {
                    HStack(spacing: 4) {
                        ForEach(group.anchors, id: \.self) { anchor in
                            Text("\(ZoomCapability.focalMM(for: anchor))")
                                .font(.system(size: group.anchors.count > 1 ? 11 : 13,
                                              weight: selected == anchor ? .bold : .medium)
                                    .monospacedDigit())
                                .foregroundStyle(Color.white.opacity(selected == anchor ? 1 : 0.75))
                        }
                    }
                    .padding(.horizontal, 6)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(active ? 0.3 : 0.12), lineWidth: 0.7)
                    }
                    .contentShape(Circle())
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
