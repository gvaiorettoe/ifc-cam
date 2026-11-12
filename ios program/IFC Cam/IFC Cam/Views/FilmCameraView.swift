//
//  FilmCameraView.swift
//  IFC Cam
//
//  胶片模式拍摄页（§3.2 第 2–5 步）：取景原色所见（不加滤镜）、
//  计数器「第 N 格·A/B ｜ 已拍 M 张」、ISO 标、闪光灯、画幅紧凑选择（取景器下方）、
//  过片扳手位、左下常驻「冲洗」入口；拍满自动进入同一封卷确认。
//  待专项：对焦框 + EV 滑动、扳手 120° 拖拽手势、快门声；过片成功震动已接入。
//  已接入：可靠保存（F1，PhotoStore + 帧/计数单事务）、冲扫队列（F4，DevelopCenter 封卷即泵）；
//  模拟器 DEBUG 下快门回退确定性合成原片（SyntheticCapture），真机永远真实采集。
//

import AVFoundation
import SwiftUI

/// 已接受的快门先同步给触觉/视觉反馈，再等待真实采集与可靠保存。
@MainActor
enum FilmShutterSequence {
    static func perform(feedback: () -> Void, capture: () async -> Void) async {
        feedback()
        await capture()
    }
}

/// Original compact winding control, based on the folding crank silhouette of
/// medium-format cameras rather than a copied product image.
/// Reference: https://www.hasselblad.com/about/history/500-series
private struct FilmAdvanceCrank: View {
    let isWinding: Bool
    let isReady: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.gradient)
                .overlay { Circle().strokeBorder(.gray.opacity(0.8), lineWidth: 2) }
                .frame(width: 32, height: 32)
            Circle()
                .strokeBorder(.white.opacity(0.35), lineWidth: 1)
                .frame(width: 23, height: 23)
            Circle()
                .fill(isReady ? Color.orange : Color.gray)
                .frame(width: 6, height: 6)
            Capsule()
                .fill(LinearGradient(colors: [.white, .gray, .black], startPoint: .top, endPoint: .bottom))
                .frame(width: 7, height: 26)
                .offset(y: -22)
                .overlay(alignment: .top) {
                    Circle().fill(.black).overlay { Circle().strokeBorder(.gray, lineWidth: 2) }
                        .frame(width: 13, height: 13)
                        .offset(y: -32)
                }
                .rotationEffect(.degrees(isWinding ? 155 : -35), anchor: .bottom)
        }
        .frame(width: 48, height: 44)
        .accessibilityHidden(true)
    }
}

/// Visual focusing-screen etching inspired by a split-image/microprism screen.
/// It does not move the optical image or change camera focus.
/// https://cdn.hasselblad.com/de1723ad-7672-46d0-9751-d66c028078cc_nasa_astronauts_photography_manual_by_hasselblad.pdf
private struct FocusScreenOverlay: View {
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = min(46.0, side * 0.13)
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.24), lineWidth: 9)
                    .frame(width: radius * 2 + 19, height: radius * 2 + 19)
                    .overlay {
                        Circle().strokeBorder(.black.opacity(0.30), lineWidth: 1)
                    }
                Circle()
                    .strokeBorder(.white.opacity(0.72), lineWidth: 1)
                    .frame(width: radius * 2, height: radius * 2)
                // Keep both halves on the same center line; the optical split is
                // conveyed by the ring, not by misaligned etched marks.
                Path { path in
                    path.move(to: CGPoint(x: center.x - radius, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + radius, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - radius - 23))
                    path.addLine(to: CGPoint(x: center.x, y: center.y - radius - 8))
                    path.move(to: CGPoint(x: center.x, y: center.y + radius + 8))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + radius + 23))
                    path.move(to: CGPoint(x: center.x - radius - 23, y: center.y))
                    path.addLine(to: CGPoint(x: center.x - radius - 8, y: center.y))
                    path.move(to: CGPoint(x: center.x + radius + 8, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + radius + 23, y: center.y))
                }
                .stroke(.white.opacity(0.78), lineWidth: 1)
                .shadow(color: .black.opacity(0.6), radius: 1, y: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(0.92)
    }
}

struct FilmCameraView: View {
    let rollID: Int64

    @Environment(RollLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @StateObject private var camera = CameraController()

    @State private var flash: CameraFlashMode = .auto
    @State private var showDevelopConfirm = false
    @State private var showRewindConfirm = false
    @State private var showNeedAdvanceHint = false
    @State private var showShutterBlackout = false
    @State private var pinchStartZoom: Double?
    @State private var pinchCurrentZoom: Double = 1
    @State private var isAdvancing = false
    @State private var isCapturing = false
    @State private var captureError: String?
    @State private var noteTarget: NoteTarget?
    @State private var locationCenter: LocationCenter?

    private var roll: Roll? {
        library.roll(rollID)
    }

    var body: some View {
        Group {
            if let roll {
                switch roll.status {
                case "shooting":
                    shootingBody(roll)
                default:
                    sealedBody(roll)
                }
            } else {
                ContentUnavailableView("film.rollMissing", systemImage: "film")
            }
        }
        .navigationTitle("home.modeFilm")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(HomePalette.background, for: .navigationBar)
    }

    // MARK: - 拍摄中

    @ViewBuilder
    private func shootingBody(_ roll: Roll) -> some View {
        VStack(spacing: 0) {
            topBar(roll)
            counterBar(roll)
            viewfinder(roll)
            formatPicker(roll)
            bottomBar(roll)
        }
        .background(HomePalette.background)
        .tint(Color.primary)
        .ifcOnCameraCapture { tapShutter(roll) }
        .task {
            camera.hapticsEnabled = settings.haptics
            if locationCenter == nil {
                locationCenter = LocationCenter(provider: CoreLocationProvider(),
                                                recordLocation: { settings.recordLocation })
            }
            await camera.configureIfNeeded()
            camera.start()
            await locationCenter?.prepareForShooting()
        }
        .onChange(of: settings.haptics) { _, enabled in
            camera.hapticsEnabled = enabled
        }
        .onDisappear { camera.stop() }
        .onAppear {
            if roll.isFull { showDevelopConfirm = true }
        }
        .onChange(of: roll.isFull) { _, isFull in
            // 拍满自动进入封卷确认（§3.2 第 5 步）
            if isFull { showDevelopConfirm = true }
        }
        .alert("film.developTitle", isPresented: $showDevelopConfirm) {
            Button("film.confirmDevelop", role: .destructive) {
                confirmDevelop(roll)
            }
            Button("film.keepShooting", role: .cancel) {}
        } message: {
            developMessage(roll)
        }
        .alert("camera.captureUnsaved", isPresented: Binding(
            get: { captureError != nil },
            set: { if !$0 { captureError = nil } }
        )) {
            Button("common.retry", role: .cancel) { captureError = nil }
        } message: {
            Text(captureError ?? "")
        }
        .confirmationDialog("film.rewindTitle", isPresented: $showRewindConfirm,
                            titleVisibility: .visible) {
            Button("film.rewind") {
                if (try? library.rewindEmptyRoll(rollID: roll.requireID)) != nil {
                    router.reset(to: .filmPicker)
                }
            }
            Button("film.keepShooting", role: .cancel) {}
        } message: {
            Text("film.rewindHint")
        }
        .sheet(item: $noteTarget) { target in
            FrameNoteSheet(rollID: roll.requireID, seq: target.seq)
        }
    }

    private func topBar(_ roll: Roll) -> some View {
        HStack {
            Button { flash = flash.next } label: {
                Image(systemName: flash.symbolName)
                    .frame(width: 34, height: 34)
                    .background(CameraGlassBackground(Circle()))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            Spacer()
            if camera.canSwitchCamera {
                CameraPositionSwitchButton(iconColor: .primary, scrimColor: .clear) {
                    Task { await camera.switchCamera() }
                }
                .disabled(camera.isSwitchingCamera)
            }
            // ISO 标（右上角）：紧凑小尺寸（2026-10-26 真机反馈「设置太大」）
            Text("film.iso \(library.stock(for: roll).iso)")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(CameraGlassBackground(Capsule()))
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    /// 计数器「第 N 格·A/B ｜ 已拍 M 张」（张数与格位分开显示，技术修正 #8）。
    private func counterBar(_ roll: Roll) -> some View {
        HStack {
            // 复数待 String Catalog 变体（shot/shots）
            Text("film.counter \(roll.displaySeq) \(roll.slotSuffix) \(roll.shotCount)")
                .font(.subheadline.monospacedDigit())
            Spacer()
            if roll.isFull {
                Text("film.rollFull")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            } else if showNeedAdvanceHint {
                Text("film.needAdvanceHint")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    /// 取景器：胶片模式不加滤镜（原色所见，决策 #19）。
    private func viewfinder(_ roll: Roll) -> some View {
        ZStack {
            CameraPreview(
                session: camera.session,
                isMirrored: camera.cameraPosition == .front
            )
                .aspectRatio(0.73, contentMode: .fit)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            if let error = camera.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
            }
            if roll.halfMode == "twin" {
                // 半格 18×24 构图遮罩占位（决策 #10；待真机取景叠加）
                HStack(spacing: 0) {
                    Color.clear
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1)
                    Color.clear
                }
            }
            if !settings.reduceMotion && (showShutterBlackout || isCapturing || roll.isPendingAdvance) {
                // Ground-glass impression: keep color and shape from the live
                // preview, but remove enough detail to prevent normal framing.
                // https://www.cameramanuals.org/hasselblad/hasselblad_guide.pdf
                RoundedRectangle(cornerRadius: 12)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(LinearGradient(colors: [Color.black.opacity(0.12),
                                                          Color.blue.opacity(0.16),
                                                          Color.black.opacity(0.30)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                            .padding(3)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if !settings.reduceMotion && (showShutterBlackout || isCapturing || roll.isPendingAdvance) {
                FocusScreenOverlay()
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let capability = camera.zoomCapability, !camera.isSystemControlPresented {
                HStack(spacing: 8) {
                    if capability.allAnchors.count > 1 {
                        CameraZoomGroups(capability: capability, currentZoom: camera.zoomFactor,
                                         identifierPrefix: "film.zoom") { group in
                            guard let target = capability.nextInGroup(groupID: group.id,
                                                                      currentZoom: camera.zoomFactor) else { return }
                            IFCHaptics.light(enabled: settings.haptics)
                            Task { await camera.setZoom(target) }
                        }
                    }
                }
                // iPhone 17 Pro 截图里比普通模式高约 16pt；
                // 让焦段按钮到取景框下沿的视觉间距一致。
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .animation(.easeInOut(duration: 0.34), value: !settings.reduceMotion && (showShutterBlackout || isCapturing || roll.isPendingAdvance))
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    if pinchStartZoom == nil { pinchStartZoom = camera.zoomFactor }
                    let target = (pinchStartZoom ?? 1) * value.magnification
                    pinchCurrentZoom = camera.zoomCapability?.clamp(target) ?? target
                    Task { await camera.setZoom(target) }
                }
                .onEnded { _ in
                    pinchStartZoom = nil
                    if let capability = camera.zoomCapability,
                       let snapped = capability.snappedAnchor(for: pinchCurrentZoom) {
                        IFCHaptics.light(enabled: settings.haptics)
                        Task { await camera.setZoom(snapped) }
                    }
                }
        )
    }

    /// 画幅紧凑选择（135 / 半格互斥）。仅完整画格之间可切换（§5.3）。
    private func formatPicker(_ roll: Roll) -> some View {
        VStack(spacing: 6) {
            CameraFormatSwitch(
                selection: formatBinding(roll),
                fullTitle: "format.full",
                twinTitle: "format.twin",
                isDisabled: roll.isPendingAdvance || roll.currentSlot == "B"
            )

            if let seq = noteTargetSeq(roll) {
                Button {
                    noteTarget = NoteTarget(seq: seq)
                } label: {
                    Label("frame.noteAction", systemImage: "square.and.pencil")
                        .font(.caption)
                }
                .accessibilityIdentifier("frame.noteAction")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private func formatBinding(_ roll: Roll) -> Binding<FilmFormat> {
        Binding(
            get: { roll.filmFormat },
            set: { try? library.setFormat(rollID: roll.requireID, $0) }
        )
    }

    // MARK: - 底栏：冲洗 / 快门 / 扳手

    private func bottomBar(_ roll: Roll) -> some View {
        HStack {
            Button {
                if roll.shotCount == 0 { showRewindConfirm = true }
                else { showDevelopConfirm = true }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: roll.shotCount == 0 ? "arrow.uturn.backward" : "testtube.2")
                        .font(.title2)
                    Group {
                        if roll.shotCount == 0 { Text("film.rewind") }
                        else { Text("film.develop") }
                    }
                    .font(.caption2)
                }
                .foregroundStyle(.primary)
                .frame(width: 64)
            }
            .accessibilityIdentifier(roll.shotCount == 0 ? "film.rewind" : "film.develop")

            Spacer()

            Button { tapShutter(roll) } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(shutterFill(roll))
                        .frame(width: 56, height: 56)
                }
                .background(CameraGlassBackground(Circle()))
                .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
            }
            .buttonStyle(.plain)
            .disabled(roll.isFull)
            .accessibilityLabel("camera.shutter")
            .accessibilityIdentifier("film.shutter")

            Spacer()

            // Reduce Motion skips the crank and automatically clears the frame lock.
            if !settings.reduceMotion {
            Button { advance(roll) } label: {
                VStack(spacing: 4) {
                    FilmAdvanceCrank(isWinding: isAdvancing, isReady: roll.isPendingAdvance)
                        .frame(width: 48, height: 44)
                    Text("film.advance")
                        .font(.caption2)
                }
                .frame(width: 64)
                .foregroundStyle(roll.isPendingAdvance ? Color.primary : Color.secondary)
            }
            .disabled(!roll.isPendingAdvance || isAdvancing || isCapturing)
            .accessibilityIdentifier("film.advance")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func shutterFill(_ roll: Roll) -> Color {
        .white.opacity(roll.isPendingAdvance && !settings.reduceMotion && !settings.freeAdvance ? 0.58 : 1)
    }

    private func tapShutter(_ roll: Roll) {
        guard !isCapturing else { return }
        if roll.isPendingAdvance && !settings.freeAdvance && !settings.reduceMotion {
            // 未过片：拒绝（轻晃 + 双短震待接入 Haptics，§5.2 第 5 步）
            withAnimation(.easeInOut(duration: 0.2)) {
                showNeedAdvanceHint = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation { showNeedAdvanceHint = false }
            }
            return
        }
        showNeedAdvanceHint = false
        // 免过片模式：先自动过片再拍（默认关，保留扳手仪式）
        if (settings.freeAdvance || settings.reduceMotion), roll.isPendingAdvance, !roll.isFull {
            _ = try? library.advance(rollID: roll.requireID)
        }
        isCapturing = true
        library.developCenter?.noteShutterStarted()
        // 接受快门即黑屏 + 震动；真实采集与可靠保存异步继续，不预览照片（决策 #30）。
        Task {
            await FilmShutterSequence.perform(feedback: {
                showShutterBlackout = !settings.reduceMotion
                IFCHaptics.light(enabled: settings.haptics)
                FilmMechanicalSounds.shared.playShutter(enabled: settings.sounds)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    showShutterBlackout = false
                }
            }, capture: {
                guard let photo = await capturePhoto(roll: roll) else {
                    captureError = camera.lastError ?? String(localized: "camera.captureNotReady")
                    isCapturing = false
                    return
                }
                do {
                    _ = try await library.recordShotAsync(
                        rollID: roll.requireID,
                        photo: photo,
                        location: locationCenter?.lastFix
                    )
                    // Full-resolution rendering belongs to develop, after leaving
                    // the camera. Competing GPU work made advancing feel sticky.
                } catch {
                    print("[FilmCameraView] record shot failed: \(error)")
                    captureError = "\(String(localized: "camera.saveFailed"))\n\(error.localizedDescription)"
                }
                isCapturing = false
            })
        }
    }

    /// 采集一张原片：真机走 CameraController；模拟器（无相机硬件）DEBUG 下回退确定性合成图，
    /// 让「拍 → 封卷 → 冲扫 → 拉卷」环路在模拟器与 UI 测试中可演。Release/真机绝不回退。
    private func capturePhoto(roll: Roll) async -> CapturedPhoto? {
        if let real = await camera.capturePhoto(flashMode: flash) {
            return real
        }
        #if DEBUG && targetEnvironment(simulator)
        return SyntheticCapture.photo(index: roll.shotCount)
        #else
        return nil
        #endif
    }

    private func advance(_ roll: Roll) {
        guard !isAdvancing, !isCapturing else { return }
        IFCHaptics.windStart(enabled: settings.haptics)
        FilmMechanicalSounds.shared.playWind(enabled: settings.sounds)
        // A measured wind, then a shorter spring return. The state write happens
        // after the outward stroke, so the frosted finder clears on completion.
        withAnimation(.easeInOut(duration: 0.34)) { isAdvancing = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(340))
            if (try? library.advance(rollID: roll.requireID)) != nil {
                IFCHaptics.windEnd(enabled: settings.haptics)
            }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { isAdvancing = false }
        }
    }

    // MARK: - 半格旁注入口（A/B 共用一条，存于 A；写字界面不显示原片，决策 #30）

    /// 当前可写旁注的格：优先当前格（已拍 A），否则上一格（已拍 A 待 B 或已成对）。
    private func noteTargetSeq(_ roll: Roll) -> Int? {
        guard roll.halfMode == "twin" else { return nil }
        let frames = library.frames(rollID: roll.requireID)
        func hasPhotoA(_ seq: Int) -> Bool {
            frames.contains { $0.seq == seq && $0.halfSlot != "B" && $0.photoID != nil }
        }
        if hasPhotoA(roll.currentSeq) { return roll.currentSeq }
        if hasPhotoA(roll.currentSeq - 1) { return roll.currentSeq - 1 }
        return nil
    }

    // MARK: - 封卷

    @ViewBuilder
    private func developMessage(_ roll: Roll) -> some View {
        // 复数待 String Catalog 变体（shot/shots、frame/frames）
        Text("develop.stats \(roll.shotCount) \(roll.photoCapacity)")
        let blankHalf = library.blankHalfCount(rollID: roll.requireID)
        if blankHalf > 0 {
            Text("develop.blankHalf \(blankHalf)")
        }
        let unwritten = library.unwrittenNoteCount(rollID: roll.requireID)
        if unwritten > 0 {
            Text("develop.blankNotes \(unwritten)")
        }
        Text("film.developWarn")
    }

    private func confirmDevelop(_ roll: Roll) {
        // 封卷同步落库（落地胶卷架即「冲扫中」，决策 #14），随后前台泵后台接着跑
        do {
            try library.seal(rollID: roll.requireID)
        } catch {
            captureError = "\(String(localized: "film.sealFailed")) \(error.localizedDescription)"
            return
        }
        router.reset(to: .shelf)
        // Metal handles foreground throughput; utility QoS also keeps the CPU
        // fallback considerate when the user switches to another app.
        // https://github.com/swiftlang/swift/blob/main/stdlib/public/Concurrency/Task.swift
        Task(priority: .utility) {
            await library.startDevelop(rollID: roll.requireID)
        }
    }

    // MARK: - 已封卷

    @ViewBuilder
    private func sealedBody(_ roll: Roll) -> some View {
        VStack(spacing: 16) {
            if roll.status == "developing" {
                ProgressView(value: library.developFraction(rollID: roll.requireID) ?? 0) {
                    Text("film.developing")
                }
                Text("film.developNote")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark.seal")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                Text("film.sealed")
                    .font(.headline)
            }
            NavigationLink(value: AppRoute.shelf) {
                Text("film.goShelf")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 画格旁注（sheet 以格号标识，符合 .sheet(item:) 模式）

private struct NoteTarget: Identifiable {
    let seq: Int
    var id: Int { seq }
}

/// 半格旁注输入：仅显示画格位置与输入状态，不显示原片（决策 #30）。
/// 语音随手记（决策 #29/#31，2026-10-22 接入生产 UI）：麦克风按钮起停识别，
/// 识别文字并入草稿；拒绝/中断/失败都保留已识别文字，拒绝时给中文引导与去设置。
private struct FrameNoteSheet: View {
    let rollID: Int64
    let seq: Int

    @Environment(RollLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var text: String
    /// 语音中枢（懒创建）；baseText = 起录时已有草稿，识别文字并接其后。
    @State private var voice: VoiceNoteCenter?
    @State private var baseText = ""
    @State private var voiceNotice: VoiceNotice?

    private enum VoiceNotice {
        case denied, kept
    }

    init(rollID: Int64, seq: Int) {
        self.rollID = rollID
        self.seq = seq
        _text = State(initialValue: "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("frame.position \(seq)")
                        .font(.headline)
                    Text("frame.noteShared")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextField("frame.notePlaceholder", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                    HStack(spacing: 12) {
                        Button {
                            Task { await toggleVoice() }
                        } label: {
                            Label("frame.noteVoice",
                                  systemImage: voice?.isRecording == true ? "stop.circle.fill" : "mic")
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("frame.noteVoice")
                        if voice?.isRecording == true {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    if let voiceNotice {
                        noticeView(voiceNotice)
                    }
                }
            }
            .navigationTitle("frame.noteTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if voice?.isRecording == true {
                            // 录音中点完成：先收尾识别、并入最终文字，再保存
                            Task {
                                await voice?.stop()
                                mergeRecognized(voice?.state.keptText ?? "")
                                try? library.writeNote(rollID: rollID, seq: seq, text: text)
                                dismiss()
                            }
                        } else {
                            try? library.writeNote(rollID: rollID, seq: seq, text: text)
                            dismiss()
                        }
                    } label: {
                        ConfirmToolbarLabel()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            // 初值取自 A 帧现存旁注（决策 #29：文字只存 A）
            text = library.frames(rollID: rollID)
                .first { $0.seq == seq && $0.halfSlot != "B" }?.note ?? ""
        }
        .onChange(of: voice?.state) { _, newState in
            guard let newState else { return }
            switch newState {
            case .recording, .done:
                mergeRecognized(newState.keptText)
                if case .done = newState {
                    voiceNotice = nil
                    voice?.reset()
                }
            case .denied:
                mergeRecognized(newState.keptText)
                voiceNotice = .denied
            case .interrupted, .failed:
                mergeRecognized(newState.keptText)
                voiceNotice = .kept
            case .idle:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 退后台/来电：保留已识别文字（决策 #31）
            if phase != .active, voice?.isRecording == true {
                voice?.interrupt()
            }
        }
    }

    /// 起停语音识别。
    private func toggleVoice() async {
        if voice?.isRecording == true {
            await voice?.stop()
            return
        }
        if voice == nil {
            voice = VoiceNoteCenter(transcriber: SystemSpeechTranscriber())
        }
        baseText = text
        voiceNotice = nil
        await voice?.start()
    }

    /// 识别文字并入草稿：接在起录前文字之后（重复应用幂等）。
    private func mergeRecognized(_ recognized: String) {
        let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = trimmed
        } else {
            text = baseText + " " + trimmed
        }
    }

    @ViewBuilder
    private func noticeView(_ notice: VoiceNotice) -> some View {
        switch notice {
        case .denied:
            // 拒绝/录音中被撤销授权：中文引导 + 去设置，键盘继续输入
            HStack(spacing: 8) {
                Text("frame.noteVoiceDenied")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("common.openSettings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .font(.caption.weight(.medium))
            }
        case .kept:
            Text("frame.noteVoiceKept")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview("拍摄中") {
    FilmCameraActivePreview()
}

/// 预览宿主：同一 RollLibrary 实例既提供 rollID 又注入环境。
private struct FilmCameraActivePreview: View {
    @State private var library = RollLibrary.preview

    var body: some View {
        NavigationStack {
            if let roll = library.activeRoll {
                FilmCameraView(rollID: roll.requireID)
            }
        }
        .environment(library)
        .environment(AppRouter())
        .environment(AppSettings())
    }
}
