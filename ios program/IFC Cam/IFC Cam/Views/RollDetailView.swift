//
//  RollDetailView.swift
//  IFC Cam
//
//  卷内浏览（拉卷，§3.4/决策 #11）：横向拉卷，画格同高、宽度随照片比例，
//  齿孔在上下两边，序号 1…N 固定不可乱序；底部缩略导航。
//  任务 A 接真：已成片卷的画格展示 rendered/ 成片（CGImageSource 降采样，绝不读全分辨率）；
//  未渲出/失败帧维持潜影占位，不泄露未冲扫内容。
//  底片可见性（决策 #30）：未冲扫的卷不展开底片，仅显示暗袋提示；
//  「暗袋探视 / 掀盖验卷」潜影入口见 LatentPeekView（玻璃材质 + 未显影印章）。
//  旁注：封卷前文字经 FilmCameraView 写入；本页（已封卷）只能追加档案备注（决策 #29）。
//

import SwiftUI
import ImageIO

struct RollDetailView: View {
    let rollID: Int64

    @Environment(RollLibrary.self) private var library
    @ScaledMetric(relativeTo: .caption2) private var filmTrackHeight: CGFloat = 270
    @State private var showPeek = false
    @State private var archiveTarget: NoteTarget?
    @State private var showExport = false
    @State private var showArchive = false

    private var roll: Roll? {
        library.roll(rollID)
    }

    var body: some View {
        Group {
            if let roll {
                switch roll.status {
                case "developed":
                    filmStrip(roll)
                default:
                    darkbagNotice(roll)
                }
            } else {
                ContentUnavailableView("film.rollMissing", systemImage: "film")
            }
        }
        .navigationTitle(roll?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if roll?.kind == "imported" {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showArchive = true } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("rollArchive.title")
                    .accessibilityIdentifier("rollDetail.archive")
                }
            }
            if roll?.status == "developed" {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showExport = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("export.title")
                    .accessibilityIdentifier("rollDetail.export")
                }
            }
        }
        .task {
            library.refresh()
            library.reloadFrames(rollID: rollID)
        }
        .sheet(isPresented: $showPeek) {
            LatentPeekView(rollID: rollID)
                .environment(library)
        }
        .sheet(item: $archiveTarget) { target in
            ArchiveNoteSheet(rollID: rollID, seq: target.seq)
                .environment(library)
        }
        .sheet(isPresented: $showExport) {
            RollExportSheet(rollID: rollID)
                .environment(library)
        }
        .sheet(isPresented: $showArchive) {
            if let roll {
                RollArchiveSheet(roll: roll, stock: library.stock(for: roll))
            }
        }
    }

    // MARK: - 横向拉卷

    @ViewBuilder
    private func filmStrip(_ roll: Roll) -> some View {
        let exposed = library.displayFrames(rollID: roll.requireID)
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ZStack {
                    Color(.black.opacity(0.92))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(exposed) { frame in
                                FrameCell(
                                    frame: frame,
                                    halfFormat: roll.halfMode == "twin",
                                    renderedDirectory: library.rollStore.renderedDirectory,
                                    onArchiveNote: { archiveTarget = NoteTarget(seq: frame.seq) }
                                )
                                .id(frame.id)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                    }
                    .frame(height: filmTrackHeight)
                    .overlay(alignment: .top) { SprocketStrip() }
                    .overlay(alignment: .bottom) { SprocketStrip() }
                }
                .frame(maxHeight: .infinity)

                // W6 四类时间戳：拍摄（无 EXIF = 未知日期，不用当前冒充）/ 封卷 / 冲洗各自独立
                if let roll = library.roll(rollID), let meta = metaCaption(roll) {
                    Text(meta)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }

                Text("rollDetail.hint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)

                // 底部缩略导航：点按跳转，序号固定不可乱序（§3.4）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(exposed) { frame in
                            Button {
                                withAnimation {
                                    proxy.scrollTo(frame.id, anchor: .center)
                                }
                            } label: {
                                Text("\(frame.seq)")
                                    .font(.caption2.monospacedDigit())
                                    .frame(width: 36, height: 28)
                                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
        }
        .background(Color(.systemBackground))
    }

    /// W6 时间戳说明行：拍摄 / 封卷 / 冲洗各自独立；导入卷拍摄时间无 EXIF 显示未知日期。
    private func metaCaption(_ roll: Roll) -> String? {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        let unknown = String(localized: "roll.dateUnknown")
        var parts: [String] = []
        if roll.kind == "imported" {
            let shotDate = roll.startedAt?.formatted(style) ?? unknown
            parts.append(String(localized: "rollDetail.metaShot \(shotDate)"))
            if let sealedAt = roll.sealedAt {
                parts.append(String(localized: "rollDetail.metaSealed \(sealedAt.formatted(style))"))
            }
        } else {
            if let startedAt = roll.startedAt {
                parts.append(String(localized: "rollDetail.metaShot \(startedAt.formatted(style))"))
            }
            if let sealedAt = roll.sealedAt {
                parts.append(String(localized: "rollDetail.metaSealed \(sealedAt.formatted(style))"))
            }
            if let developedAt = roll.developedAt {
                parts.append(String(localized: "rollDetail.metaDeveloped \(developedAt.formatted(style))"))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 暗袋（决策 #30）

    @ViewBuilder
    private func darkbagNotice(_ roll: Roll) -> some View {
        ContentUnavailableView {
            Label("rollDetail.darkbagTitle", systemImage: "bag.fill")
        } description: {
            Text("rollDetail.darkbagHint")
        } actions: {
            // 暗袋探视 / 掀盖验卷：潜影微缩底片（原图低饱和，未显影印章，绝不展示调色成片）
            Button("rollDetail.peekEntry") { showPeek = true }
                .accessibilityIdentifier("rollDetail.peekEntry")
        }
    }

    /// sheet 以格号标识（符合 .sheet(item:) 模式）。
    private struct NoteTarget: Identifiable {
        let seq: Int
        var id: Int { seq }
    }
}

/// 齿孔条（上下两边，决策 #11）。
private struct SprocketStrip: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<40, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.white.opacity(0.75))
                    .frame(width: 12, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// 单个画格：整格一张照片；半格 A/B 并排（提前封卷 B 留白为空白占位，§5.3）。
private struct FrameCell: View {
    let frame: RollDisplayFrame
    let halfFormat: Bool
    let renderedDirectory: URL
    let onArchiveNote: () -> Void

    /// 长文旁注展开态（W7 ③：卡片内适配，超长给展开/收起而不是裁掉）。
    @State private var noteExpanded = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                PhotoSlot(frame: frame.a, label: halfFormat ? "A" : nil, renderedDirectory: renderedDirectory)
                if halfFormat {
                    PhotoSlot(frame: frame.b, label: "B", renderedDirectory: renderedDirectory)
                }
            }
            .frame(height: 180)

            Text(label)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))

            if let note = frame.a?.note {
                VStack(spacing: 2) {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(noteExpanded ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 120)
                    if NoteTextLayout.needsExpansion(
                        text: note, width: 120,
                        font: UIFont.systemFont(ofSize: 11), maxLines: 2
                    ) {
                        Button(noteExpanded ? "rollDetail.noteLess" : "rollDetail.noteMore") {
                            withAnimation(.easeInOut(duration: 0.2)) { noteExpanded.toggle() }
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.accentColor.opacity(0.9))
                        .accessibilityIdentifier("rollDetail.noteToggle.\(frame.seq)")
                    }
                }
            }
            if let archiveNote = frame.a?.archiveNote {
                Text("rollDetail.archiveNote \(archiveNote)")
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.8))
                    .lineLimit(1)
            }
            // 档案备注入口（封卷后只追加、不改原文，决策 #29）
            if frame.a?.photoID != nil {
                Button(action: onArchiveNote) {
                    Label("rollDetail.archiveNoteAction", systemImage: "square.and.pencil")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rollDetail.archiveNote.\(frame.seq)")
            }
        }
        .padding(.vertical, 20)
        .accessibilityIdentifier("rollDetail.frame.\(frame.seq)")
    }

    private var label: String {
        halfFormat ? "\(frame.seq)A · \(frame.seq)B" : "\(frame.seq)"
    }
}

/// 画格照片位：成片已渲出 → 降采样缩略图；未渲出/失败 → 潜影占位（不泄露原图，决策 #30）。
private struct PhotoSlot: View {
    let frame: Frame?
    let label: String?
    let renderedDirectory: URL
    @State private var photoAspect: CGFloat = 2.0 / 3.0

    private var renderedURL: URL? {
        guard let frame,
              ["rendered", "degraded"].contains(frame.renderStatus),
              let name = frame.renderedPath else { return nil }
        return renderedDirectory.appendingPathComponent(name)
    }

    var body: some View {
        ZStack {
            if let renderedURL {
                DownsampledImageView(url: renderedURL, maxPixelSize: 600)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(.white.opacity(0.08))
                    .overlay {
                        Text("rollDetail.blank")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                    }
            }
        }
        .aspectRatio(photoAspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .topLeading) {
            if let label {
                Text(label)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(4)
            }
        }
        .task(id: renderedURL) {
            guard let renderedURL,
                  let source = CGImageSourceCreateWithURL(renderedURL as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  height.doubleValue > 0 else { return }
            photoAspect = CGFloat(width.doubleValue / height.doubleValue)
        }
    }
}

/// 档案备注输入（已封卷）：只追加 archive_note，不动原旁注与成片（决策 #29）。
private struct ArchiveNoteSheet: View {
    let rollID: Int64
    let seq: Int

    @Environment(RollLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("frame.position \(seq)")
                        .font(.headline)
                    Text("rollDetail.archiveNoteHint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextField("frame.notePlaceholder", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle("rollDetail.archiveNoteAction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") {
                        try? library.appendArchiveNote(rollID: rollID, seq: seq, text: text)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// 预览宿主：同一 RollLibrary 实例既提供 rollID 又注入环境。
private struct RollDetailPreviewHost: View {
    let developed: Bool
    @State private var library = RollLibrary.preview

    var body: some View {
        let roll = developed
            ? library.rolls.first { $0.status == "developed" }
            : library.activeRoll
        NavigationStack {
            if let roll {
                RollDetailView(rollID: roll.requireID)
            }
        }
        .environment(library)
        .environment(AppSettings())
    }
}

#Preview("已成片") {
    RollDetailPreviewHost(developed: true)
}

#Preview("暗袋") {
    RollDetailPreviewHost(developed: false)
}
