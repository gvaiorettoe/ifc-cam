//
//  TwinNoteView.swift
//  IFC Cam
//
//  半格·随拍随记的同格选择页（§3.1 / Web note.js twin 模式）：
//  半格开时拍完第一张 push 进本页，底片条左半为刚拍的照片，右半三态——
//  选择（「记录一下」/「再拍一张」）→ 信纸编辑器（虚线行 + emoji + 语音）→ 迷你取景器。
//  第二张与第一张同格同款滤镜（halfframe_group_id 共享、filmSimID 跟随）。
//  返回弹三选：保存为 135 画幅（清分组）/ 放弃这张照片（删除）/ 继续拍摄。
//
//  排版铁律：横拍 → 上图下文（齿孔左右）；竖拍 → 左图右文（齿孔上下）；
//  照片:文字 = 1:1，照片原始比例不可破坏。
//

import SwiftUI

/// 同格排版方向（纯函数可单测）。
enum TwinLayout {
    /// 按 EXIF 方向转正后的可视宽高判定横竖拍：方向 5–8 为旋转 90/270 系，宽高互换。
    static func isLandscape(orientation: Int32, width: Int32, height: Int32) -> Bool {
        let rawLandscape = width > height
        let swapped = (5...8).contains(Int(orientation))
        return swapped ? !rawLandscape : rawLandscape
    }
}

struct TwinNoteView: View {
    /// 半格第一张的照片 ID。
    let photoID: String

    private enum TwinPhase {
        case choice, note, shoot
    }

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    /// 第二张的独立采集会话（进入「再拍一张」才配置启动，离开即停）。
    @StateObject private var secondCamera = CameraController()

    @State private var record: PhotoRecord?
    @State private var phase: TwinPhase = .choice
    @State private var noteDraft = ""
    @State private var showExitDialog = false
    @State private var isWorking = false
    @State private var saveFailed = false

    var body: some View {
        VStack(spacing: 0) {
            filmstrip
            actionsBar
        }
        .background(Color(.systemBackground))
        .navigationTitle("twin.title")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showExitDialog = true } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("common.back")
                .accessibilityIdentifier("twin.back")
            }
        }
        // 退出这一格？（Web leaveTwin 三选）
        .confirmationDialog("twin.exitTitle", isPresented: $showExitDialog, titleVisibility: .visible) {
            Button("twin.saveAs135") { Task { await saveAs135() } }
            Button("twin.discardPhoto", role: .destructive) { Task { await discardPhoto() } }
            Button("twin.continueShooting", role: .cancel) {}
        } message: {
            Text("twin.exitWarning")
        }
        .alert("camera.saveFailed", isPresented: $saveFailed) {
            Button("common.done") {}
        }
        .task {
            record = library.photos.first { $0.id == photoID }
        }
        .onDisappear {
            secondCamera.stop()
        }
    }

    // MARK: - 底片条（照片 : 另一半 = 1:1，齿孔带随方向旋转）

    @ViewBuilder
    private var filmstrip: some View {
        if let record {
            let landscape = TwinLayout.isLandscape(
                orientation: record.orientation, width: record.width, height: record.height)
            Group {
                if landscape {
                    HStack(spacing: 0) {
                        SprocketBand(vertical: true)
                        VStack(spacing: 0) {
                            photoCell(record)
                            halfCell(record)
                        }
                        SprocketBand(vertical: true)
                    }
                } else {
                    VStack(spacing: 0) {
                        SprocketBand(vertical: false)
                        HStack(spacing: 0) {
                            photoCell(record)
                            halfCell(record)
                        }
                        SprocketBand(vertical: false)
                    }
                }
            }
            .background(Color(ifcHex: "1D1915"))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(8)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 刚拍的第一张：黑底、完整比例（fit 不裁切）。
    private func photoCell(_ record: PhotoRecord) -> some View {
        NormalPhotoImage(record: record, maxPixelSize: 1200, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .clipped()
    }

    /// 另一半：选择 / 信纸编辑器 / 迷你取景器三态。
    @ViewBuilder
    private func halfCell(_ record: PhotoRecord) -> some View {
        switch phase {
        case .choice:
            VStack(spacing: 12) {
                Text("twin.choiceHint")
                    .font(.caption)
                    .tracking(1.5)
                    .foregroundStyle(Color(ifcHex: "716554"))
                Button { phase = .note } label: {
                    Text("twin.recordNote")
                        .frame(maxWidth: 190)
                }
                .buttonStyle(.borderedProminent)
                Button { startSecondShoot() } label: {
                    Text("twin.shootAgain")
                        .frame(maxWidth: 190)
                }
                .buttonStyle(.bordered)
                .tint(Color(ifcHex: "CBBB9D"))
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(ifcHex: "F3EAD6"))
        case .note:
            NoteEditingView(text: $noteDraft)
                .padding(10)
                .foregroundStyle(Color(ifcHex: "3A3126"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(ifcHex: "F3EAD6"))
        case .shoot:
            CameraPreview(session: secondCamera.session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .clipped()
        }
    }

    // MARK: - 底部动作条（选择态无动作，按钮在另一半内——同 Web）

    @ViewBuilder
    private var actionsBar: some View {
        HStack(spacing: 10) {
            switch phase {
            case .choice:
                EmptyView()
            case .note:
                backToChoiceButton
                Spacer()
                Button("common.done") { Task { await saveNote() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
            case .shoot:
                backToChoiceButton
                Spacer()
                Button { Task { await shootSecond() } } label: {
                    Text("camera.shoot")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)
                .accessibilityIdentifier("twin.shootSecond")
            }
        }
        .padding(14)
        .frame(minHeight: 44)
    }

    private var backToChoiceButton: some View {
        Button { backToChoice() } label: {
            Image(systemName: "chevron.left")
                .frame(width: 42, height: 42)
                .overlay {
                    Circle().strokeBorder(Color(.separator))
                }
        }
        .accessibilityLabel("common.back")
        .accessibilityIdentifier("twin.backToChoice")
    }

    // MARK: - 状态迁移与动作

    private func backToChoice() {
        if phase == .shoot {
            secondCamera.stop()
        }
        phase = .choice
    }

    private func startSecondShoot() {
        phase = .shoot
        Task {
            await secondCamera.configureIfNeeded()
            secondCamera.start()
        }
    }

    /// 记录一下 → 好了：旁注写库（空串归一 nil），回拍摄页。
    private func saveNote() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await library.updateNote(photoID: photoID, note: noteDraft)
            dismiss()
        } catch {
            saveFailed = true
            print("[TwinNoteView] note save failed: \(error)")
        }
    }

    /// 再拍一张：与第一张同格（共享分组 ID）、同款滤镜（Web：pair_with_id + film_id）。
    private func shootSecond() async {
        guard let record, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        var captured = await secondCamera.capturePhoto()
        #if DEBUG && targetEnvironment(simulator)
        // 模拟器 DEBUG 回退确定性合成原片（与 FilmCameraView 同一纪律）；真机永远真实采集。
        if captured == nil {
            captured = SyntheticCapture.photo(index: Int(Date().timeIntervalSince1970) % 997)
        }
        #endif
        guard let captured else {
            saveFailed = true
            return
        }
        // 分组兜底：第一张异常缺分组时补生成并回填，保证同格成对。
        let groupID = record.halfframeGroupID ?? UUID().uuidString
        do {
            if record.halfframeGroupID == nil {
                try await library.assignHalfframeGroup(photoID: record.id, groupID: groupID)
            }
            try await library.save(captured, filmSimID: record.filmSimID,
                                   halfframeGroupID: groupID)
            secondCamera.stop()
            dismiss()
        } catch {
            saveFailed = true
            print("[TwinNoteView] second shot save failed: \(error)")
        }
    }

    /// 退出三选 ①：保留照片、清分组（成为 135 画幅单张），画幅偏好改回 135。
    private func saveAs135() async {
        do {
            try await library.assignHalfframeGroup(photoID: photoID, groupID: nil)
        } catch {
            saveFailed = true
            return
        }
        settings.normalHalfMode = false
        dismiss()
    }

    /// 退出三选 ②：放弃这张照片（记录 + 原图 + 实况配对视频一并删除）。
    private func discardPhoto() async {
        do {
            try await library.delete(photoID: photoID)
            dismiss()
        } catch {
            saveFailed = true
            print("[TwinNoteView] discard failed: \(error)")
        }
    }
}

/// 齿孔带（概念稿 05/07：米色孔 + 深色片基）：竖拍横带（上下边）/ 横拍竖带（左右边）。
private struct SprocketBand: View {
    let vertical: Bool

    var body: some View {
        Canvas { context, size in
            let period: CGFloat = 22
            let hole: CGFloat = 8
            if vertical {
                var y: CGFloat = 7
                while y + hole <= size.height - 4 {
                    let rect = CGRect(x: (size.width - hole) / 2, y: y, width: hole, height: hole)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(Color(ifcHex: "F8F4E9").opacity(0.88))
                    )
                    y += period
                }
            } else {
                var x: CGFloat = 7
                while x + hole <= size.width - 4 {
                    let rect = CGRect(x: x, y: (size.height - hole) / 2, width: hole, height: hole)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(Color(ifcHex: "F8F4E9").opacity(0.88))
                    )
                    x += period
                }
            }
        }
        .frame(
            width: vertical ? 14 : nil,
            height: vertical ? nil : 14
        )
        .frame(maxWidth: vertical ? 14 : .infinity, maxHeight: vertical ? .infinity : 14)
        .background(Color(ifcHex: "15120E"))
        .accessibilityHidden(true)
    }
}

#Preview {
    NavigationStack {
        TwinNoteView(photoID: "preview")
    }
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}
