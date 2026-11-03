//
//  TwinNoteView.swift
//  IFC Cam
//
//  半格·随拍随记的同格选择页（§3.1 / Web note.js twin 模式）：
//  半格开时拍完第一张 push 进本页，底片条左半为刚拍的照片，右半三态——
//  选择（「记录一下」/「再拍一张」）→ 信纸编辑器，或返回普通相机拍第二张。
//  第二张与第一张同格同款滤镜（halfframe_group_id 共享、filmSimID 跟随）。
//  返回弹三选：保存为 135 画幅（清分组）/ 放弃这张照片（删除）/ 继续拍摄。
//
//  排版看系统界面方向，不看手机握持方向或照片 EXIF：旋转锁定保持竖屏时始终上图下文；
//  解除锁定且界面转为横屏时左图右文。照片:文字 = 1:1，照片原始比例不可破坏。
//

import SwiftUI

/// 同格排版方向（纯函数可单测）。
enum TwinLayout {
    /// 仅供拼图导出：按 EXIF 方向转正后的可视宽高判定横竖拍。
    static func isLandscape(orientation: Int32, width: Int32, height: Int32) -> Bool {
        let rawLandscape = width > height
        let swapped = (5...8).contains(Int(orientation))
        return swapped ? !rawLandscape : rawLandscape
    }

    static func usesSideBySide(containerSize: CGSize) -> Bool {
        containerSize.width > containerSize.height
    }
}

struct TwinNoteView: View {
    /// 半格第一张的照片 ID。
    let photoID: String

    private enum TwinPhase { case choice, note }

    /// 存储方式（两格拍完后的保存选择）：分别存储 = 两张原片保持现状直接完成；
    /// 拼图 = 按底片条预览的样子合成一张含齿孔带的成片入库（原片也保留）。
    private enum TwinSaveMode: String, CaseIterable {
        case separate, collage
    }

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var record: PhotoRecord?
    @State private var phase: TwinPhase = .choice
    @State private var noteDraft = ""
    @State private var showExitDialog = false
    @State private var isWorking = false
    @State private var saveFailed = false
    @State private var saveMode: TwinSaveMode = .separate

    private var partner: PhotoRecord? {
        guard let groupID = record?.halfframeGroupID else { return nil }
        return library.photos.first { $0.id != photoID && $0.halfframeGroupID == groupID }
    }

    var body: some View {
        VStack(spacing: 0) {
            filmstrip
            actionsBar
        }
        .background { pageBackground.ignoresSafeArea() }
        .navigationTitle("twin.title")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if partner == nil { showExitDialog = true }
                    else { dismiss() }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("common.back")
                .accessibilityIdentifier("twin.back")
            }
        }
        // 系统 alert 居中且没有 popover 箭头；保留退出三选的原动作。
        // https://developer.apple.com/documentation/swiftui/view/alert(_:isPresented:actions:message:)
        .alert("twin.exitTitle", isPresented: $showExitDialog) {
            Button("twin.saveAs135") { Task { await saveAs135() } }
            Button("twin.discardPhoto", role: .destructive) { Task { await discardPhoto() } }
            Button("twin.continueShooting", role: .cancel) {}
        } message: {
            Text("twin.exitWarning")
        }
        .confirmationDialog("camera.saveFailed", isPresented: $saveFailed,
                            titleVisibility: .visible) {
            Button("common.done") {}
        }
        .task {
            record = library.photos.first { $0.id == photoID }
        }
    }

    // MARK: - 底片条（照片 : 另一半 = 1:1，齿孔带随方向旋转）

    @ViewBuilder
    private var filmstrip: some View {
        if let record {
            GeometryReader { proxy in
                let sideBySide = TwinLayout.usesSideBySide(containerSize: proxy.size)
                Group {
                    if sideBySide {
                        HStack(spacing: 0) {
                            SprocketBand(vertical: true)
                            HStack(spacing: 0) {
                                photoCell(record)
                                if let partner { photoCell(partner) } else { halfCell }
                            }
                            SprocketBand(vertical: true)
                        }
                    } else {
                        VStack(spacing: 0) {
                            SprocketBand(vertical: false)
                            VStack(spacing: 0) {
                                photoCell(record)
                                if let partner { photoCell(partner) } else { halfCell }
                            }
                            SprocketBand(vertical: false)
                        }
                    }
                }
                .background(.thinMaterial)
                .accessibilityIdentifier(sideBySide ? "twin.filmstrip.landscape" : "twin.filmstrip.portrait")
            }
            .padding(.vertical, 8)
            .ignoresSafeArea(.container, edges: .horizontal)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 刚拍的第一张：柔化留白、完整比例（fit 不裁切）。720px 足够约半屏的展示尺寸，
    /// 且与拍摄后的预热缓存同尺寸——进本页直接命中缓存，不再跑整条调色管线。
    private func photoCell(_ record: PhotoRecord) -> some View {
        NormalPhotoImage(record: record, maxPixelSize: 720, contentMode: .fit, frostedMargins: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }

    /// 另一半：选择 / 信纸编辑器；拍第二张时返回普通相机。
    @ViewBuilder
    private var halfCell: some View {
        halfCellContent
            .environment(\.colorScheme, .dark)
            .background(Color(ifcHex: "242427"))
    }

    @ViewBuilder
    private var halfCellContent: some View {
        switch phase {
        case .choice:
            VStack(spacing: 12) {
                Text("twin.choiceHint")
                    .font(.caption)
                    .tracking(1.5)
                    .foregroundStyle(.secondary)
                Button { phase = .note } label: {
                    Text("twin.recordNote")
                        .frame(maxWidth: 190)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(ifcHex: "F7F4EF"))
                .foregroundStyle(Color(ifcHex: "242427"))
                Button { startSecondShoot() } label: {
                    Text("twin.shootAgain")
                        .frame(maxWidth: 190)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("twin.choicePanel")
        case .note:
            NoteEditingView(text: $noteDraft)
                .padding(10)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
    }

    private var pageBackground: some View {
        let colors = colorScheme == .dark
            ? ["302E2D", "242427", "1A191B"]
            : ["F7F4EF", "E9E7E5", "E3DDD5"]
        return LinearGradient(colors: colors.map { Color(ifcHex: $0) },
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - 底部动作条（选择态无动作，按钮在另一半内——同 Web；
    // 两格拍完后出现存储方式：分别存储 / 拼图，拼图按底片条预览合成成片）

    @ViewBuilder
    private var actionsBar: some View {
        HStack(spacing: 10) {
            switch phase {
            case .choice:
                if partner != nil {
                    Picker("twin.saveMode", selection: $saveMode) {
                        Text("twin.saveSeparate").tag(TwinSaveMode.separate)
                        Text("twin.saveCollage").tag(TwinSaveMode.collage)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                    .accessibilityIdentifier("twin.saveMode")
                    Spacer()
                    Button("twin.save") { Task { await finishPair() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(isWorking)
                        .accessibilityIdentifier("twin.save")
                } else {
                    EmptyView()
                }
            case .note:
                backToChoiceButton
                Spacer()
                Button("common.done") { Task { await saveNote() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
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
        phase = .choice
    }

    private func startSecondShoot() {
        router.pendingTwinPhotoID = photoID
        dismiss()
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

    /// 两格拍完后的保存：分别存储 = 直接完成（原片已在拍摄时落库）；
    /// 拼图 = 两张按胶片模拟渲染 → 按底片条预览合成（含齿孔带）→ 作为新照片入库。
    private func finishPair() async {
        guard let record, let partner, !isWorking else { return }
        switch saveMode {
        case .separate:
            dismiss()
        case .collage:
            isWorking = true
            defer { isWorking = false }
            do {
                let renderedA = try await library.renderedImageData(for: record, maxPixelSize: 1200)
                let renderedB = try await library.renderedImageData(for: partner, maxPixelSize: 1200)
                let landscape = TwinLayout.isLandscape(
                    orientation: record.orientation, width: record.width, height: record.height)
                let collage = try await Task.detached(priority: .userInitiated) {
                    try TwinCollage.render(photoA: renderedA, photoB: renderedB, landscape: landscape)
                }.value
                _ = try await library.saveTwinCollage(
                    heicData: collage.data, width: collage.width, height: collage.height)
                dismiss()
            } catch {
                saveFailed = true
                print("[TwinNoteView] collage save failed: \(error)")
            }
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
            try await library.deletePermanently(photoID: photoID)
            dismiss()
        } catch {
            saveFailed = true
            print("[TwinNoteView] discard failed: \(error)")
        }
    }
}

/// 齿孔带（概念稿 05/07：黑色片基、白色齿孔）：竖屏横带（上下边）/ 横屏竖带（左右边）。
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
                        with: .color(.white)
                    )
                    y += period
                }
            } else {
                var x: CGFloat = 7
                while x + hole <= size.width - 4 {
                    let rect = CGRect(x: x, y: (size.height - hole) / 2, width: hole, height: hole)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(.white)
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
        .background(Color.black)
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
