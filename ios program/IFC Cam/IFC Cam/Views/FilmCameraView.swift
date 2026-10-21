//
//  FilmCameraView.swift
//  IFC Cam
//
//  胶片模式拍摄页（§3.2 第 2–5 步）：取景原色所见（不加滤镜）、
//  计数器「第 N 格·A/B ｜ 已拍 M 张」、ISO 标、闪光灯、画幅紧凑选择（取景器下方）、
//  过片扳手位、左下常驻「冲洗」入口；拍满自动进入同一封卷确认。
//  待专项：对焦框 + EV 滑动、扳手 120° 拖拽手势与棘轮震动、快门声。
//  待接入：可靠保存（F1）、冲扫队列（F4）、暗袋探视（决策 #30）。
//

import SwiftUI

struct FilmCameraView: View {
    private enum FlashMode: String {
        case auto, on, off
    }

    let rollID: UUID

    @Environment(MockRollStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @StateObject private var camera = CameraController()

    @State private var flash: FlashMode = .auto
    @State private var showDevelopConfirm = false
    @State private var showNeedAdvanceHint = false
    @State private var noteTarget: NoteTarget?

    private var roll: MockRoll? {
        store.roll(id: rollID)
    }

    var body: some View {
        Group {
            if let roll {
                switch roll.status {
                case .shooting:
                    shootingBody(roll)
                case .developing, .developed:
                    sealedBody(roll)
                }
            } else {
                ContentUnavailableView("film.rollMissing", systemImage: "film")
            }
        }
        .navigationTitle("home.modeFilm")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 拍摄中

    @ViewBuilder
    private func shootingBody(_ roll: MockRoll) -> some View {
        VStack(spacing: 0) {
            topBar(roll)
            counterBar(roll)
            viewfinder(roll)
            formatPicker(roll)
            bottomBar(roll)
        }
        .background(Color(.systemBackground))
        .task {
            await camera.configureIfNeeded()
            camera.start()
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
        .sheet(item: $noteTarget) { target in
            FrameNoteSheet(roll: roll, seq: target.seq)
        }
    }

    private func topBar(_ roll: MockRoll) -> some View {
        HStack {
            Button { cycleFlash() } label: {
                Image(systemName: flashIcon)
            }
            Spacer()
            Text("film.iso \(roll.film.iso)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(.tertiarySystemFill), in: .capsule)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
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

    /// 计数器「第 N 格·A/B ｜ 已拍 M 张」（张数与格位分开显示，技术修正 #8）。
    private func counterBar(_ roll: MockRoll) -> some View {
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
    private func viewfinder(_ roll: MockRoll) -> some View {
        ZStack {
            CameraPreview(session: camera.session)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            if let error = camera.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
            }
            if roll.format == .twin {
                // 半格 18×24 构图遮罩占位（决策 #10；待真机取景叠加）
                HStack(spacing: 0) {
                    Color.clear
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1)
                    Color.clear
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    /// 画幅紧凑选择（135 / 半格互斥）。仅完整画格之间可切换（§5.3）。
    private func formatPicker(_ roll: MockRoll) -> some View {
        VStack(spacing: 6) {
            Picker("picker.formatTitle", selection: formatBinding(roll)) {
                Text("format.full").tag(FilmFormat.full)
                Text("format.twin").tag(FilmFormat.twin)
            }
            .pickerStyle(.segmented)
            .disabled(roll.pendingAdvance || roll.currentSlot == .b)

            if let seq = noteTargetSeq(roll) {
                Button {
                    noteTarget = NoteTarget(seq: seq)
                } label: {
                    Label("frame.noteAction", systemImage: "square.and.pencil")
                        .font(.caption)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private func formatBinding(_ roll: MockRoll) -> Binding<FilmFormat> {
        Binding(
            get: { roll.format },
            set: { try? roll.setFormat($0) }
        )
    }

    // MARK: - 底栏：冲洗 / 快门 / 扳手

    private func bottomBar(_ roll: MockRoll) -> some View {
        HStack {
            Button { showDevelopConfirm = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "testtube.2")
                        .font(.title2)
                    Text("film.develop")
                        .font(.caption2)
                }
                .frame(width: 64)
            }
            .disabled(roll.shotCount == 0)
            .accessibilityIdentifier("film.develop")

            Spacer()

            Button { tapShutter(roll) } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.primary, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(shutterFill(roll))
                        .frame(width: 56, height: 56)
                }
            }
            .disabled(roll.isFull)
            .accessibilityLabel("camera.shutter")
            .accessibilityIdentifier("film.shutter")

            Spacer()

            // 扳手位（待真机：沿弧线拖拽约 120° + 棘轮声震；骨架为点按）
            Button { advance(roll) } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.title2)
                    Text("film.advance")
                        .font(.caption2)
                }
                .frame(width: 64)
                .foregroundStyle(roll.pendingAdvance ? Color.accentColor : Color.secondary)
            }
            .disabled(!roll.pendingAdvance)
            .accessibilityIdentifier("film.advance")
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func shutterFill(_ roll: MockRoll) -> Color {
        roll.pendingAdvance && !settings.freeAdvance ? Color(.systemGray4) : .primary
    }

    private func tapShutter(_ roll: MockRoll) {
        if roll.pendingAdvance && !settings.freeAdvance {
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
        _ = store.tapShutter(on: roll, freeAdvance: settings.freeAdvance)
        // 待真机：取景器黑屏 ~0.2s（反光板）+ 快门声 + 快门震动；不预览照片（决策 #30）
    }

    private func advance(_ roll: MockRoll) {
        _ = try? roll.advance()
        // 待真机：拖到位弹回 + 底部齿孔带走格动画 + 计数更新动效（§5.2 第 4 步）
    }

    // MARK: - 半格旁注入口（A/B 共用一条，存于 A；写字界面不显示原片，决策 #30）

    /// 当前可写旁注的格：优先当前格（已拍 A），否则上一格（已拍 A 待 B 或已成对）。
    private func noteTargetSeq(_ roll: MockRoll) -> Int? {
        guard roll.format == .twin else { return nil }
        let current = roll.currentSeq - 1
        if roll.frames.indices.contains(current), roll.frames[current].photoA != nil {
            return roll.currentSeq
        }
        let previous = roll.currentSeq - 2
        if roll.frames.indices.contains(previous), roll.frames[previous].photoA != nil {
            return roll.currentSeq - 1
        }
        return nil
    }

    // MARK: - 封卷

    @ViewBuilder
    private func developMessage(_ roll: MockRoll) -> some View {
        // 复数待 String Catalog 变体（shot/shots、frame/frames）
        Text("develop.stats \(roll.shotCount) \(roll.photoCapacity)")
        if roll.blankHalfCount > 0 {
            Text("develop.blankHalf \(roll.blankHalfCount)")
        }
        if roll.unwrittenNoteCount > 0 {
            Text("develop.blankNotes \(roll.unwrittenNoteCount)")
        }
        Text("film.developWarn")
    }

    private func confirmDevelop(_ roll: MockRoll) {
        store.develop(roll)
        router.reset(to: .shelf)
    }

    // MARK: - 已封卷

    @ViewBuilder
    private func sealedBody(_ roll: MockRoll) -> some View {
        VStack(spacing: 16) {
            if roll.status == .developing {
                ProgressView(value: roll.developProgress) {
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
    let roll: MockRoll
    let seq: Int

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

    init(roll: MockRoll, seq: Int) {
        self.roll = roll
        self.seq = seq
        _text = State(initialValue: roll.frames[seq - 1].note ?? "")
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
                        .foregroundStyle(voice?.isRecording == true ? Color.accentColor : .primary)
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
                    Button("common.done") {
                        if voice?.isRecording == true {
                            // 录音中点完成：先收尾识别、并入最终文字，再保存
                            Task {
                                await voice?.stop()
                                mergeRecognized(voice?.state.keptText ?? "")
                                try? roll.setNote(seq: seq, text: text)
                                dismiss()
                            }
                        } else {
                            try? roll.setNote(seq: seq, text: text)
                            dismiss()
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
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
    NavigationStack {
        FilmCameraView(rollID: MockRollStore.preview.activeRoll!.id)
    }
    .environment(MockRollStore.preview)
    .environment(AppRouter())
    .environment(AppSettings())
}
