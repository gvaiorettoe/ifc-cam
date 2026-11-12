//
//  RollExportSheet.swift
//  IFC Cam
//
//  导出面板（W7 / 决策 D7，卷内页工具栏进入，仅已成片卷——决策 #30）：
//  格式版本明确：滤镜成片（默认）/ 原图（导出剥离坐标）/ 齿孔边框（即将推出，诚实列出）/
//  含文字版式（长图或多页 PDF，本卷有旁注时可用）/ Live Photo（系统相册配对）/
//  循环 MP4（社交 3 秒无缝循环）。
//  整卷导出报告分项失败并可「只重试失败项」（引擎 retryFailed，W7 ②）；
//  文件产物（长图/PDF/MP4）经系统分享面板导出。
//  版式与既有 sheet 同族（系统 Form）；导出写盘全部走 RollExporter/渲染器纪律。
//

import SwiftUI

struct RollExportSheet: View {
    let rollID: Int64

    @Environment(RollLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    private enum ExportFormat: String {
        case rendered, original, frameBorder, noteLayout, livePhoto, loopMP4
    }

    private enum NoteStyle: String {
        case longImage, multiPage
    }

    @State private var format: ExportFormat = .rendered
    @State private var noteStyle: NoteStyle = .longImage
    @State private var isRunning = false
    @State private var report: RollExportReport?
    @State private var shareURLs: [URL] = []
    @State private var errorMessage: String?
    @State private var hasLiveContent = false

    private var frames: [Frame] { library.frames(rollID: rollID) }
    private var hasNotes: Bool {
        frames.contains { $0.note?.isEmpty == false }
    }

    var body: some View {
        NavigationStack {
            Form {
                formatSection
                if format == .noteLayout {
                    Section {
                        Picker("export.noteStyle", selection: $noteStyle) {
                            Text("export.noteLongImage").tag(NoteStyle.longImage)
                            Text("export.noteMultiPage").tag(NoteStyle.multiPage)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                actionSection
                if let report { resultSection(report) }
                if !shareURLs.isEmpty { shareSection }
            }
            .navigationTitle("export.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 「好了」改对勾，放回确认位（右上），与其他面板一致
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { ConfirmToolbarLabel() }
                }
            }
        }
        .task { computeLiveAvailability() }
        .confirmationDialog("export.failed", isPresented: errorPresented,
                            titleVisibility: .visible) {
            Button("common.done") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - 格式选择（格式版本明确；不可用项诚实列出并注明）

    private var formatSection: some View {
        Section("export.formatSection") {
            formatRow(.rendered, key: "export.format.rendered", available: true)
            formatRow(.original, key: "export.format.original", available: true)
            formatRow(.frameBorder, key: "export.format.frameBorder", available: false,
                      note: "export.comingSoon")
            formatRow(.noteLayout, key: "export.format.noteLayout", available: hasNotes,
                      note: "export.noNotes")
            formatRow(.livePhoto, key: "export.format.livePhoto", available: hasLiveContent,
                      note: "export.noLive")
            formatRow(.loopMP4, key: "export.format.loopMP4", available: hasLiveContent,
                      note: "export.noLive")
        }
    }

    private func formatRow(_ value: ExportFormat, key: LocalizedStringKey,
                           available: Bool, note: LocalizedStringKey? = nil) -> some View {
        Button {
            format = value
        } label: {
            HStack {
                Image(systemName: format == value ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(format == value ? Color.accentColor : Color.secondary)
                Text(key)
                    .foregroundStyle(available ? Color.primary : Color.secondary)
                Spacer()
                if !available, let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!available)
    }

    // MARK: - 动作

    private var actionSection: some View {
        Section {
            Button {
                Task { await run() }
            } label: {
                if isRunning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("export.running")
                    }
                } else {
                    Text("export.start")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .disabled(isRunning)
            .accessibilityIdentifier("export.start")
        }
    }

    /// 结果：分项计数 + 失败可只重试失败项（W7 ②）。
    private func resultSection(_ report: RollExportReport) -> some View {
        Section {
            Text("export.resultCount \(report.succeededSeqs.count) \(report.alreadyExportedSeqs.count) \(report.failedSeqs.count)")
                .font(.subheadline)
            if !report.failedSeqs.isEmpty {
                Button {
                    Task { await retryFailed(report) }
                } label: {
                    Text("export.retryFailed")
                        .foregroundStyle(Color.accentColor)
                }
                .disabled(isRunning)
                .accessibilityIdentifier("export.retryFailed")
            }
        }
    }

    private var shareSection: some View {
        Section {
            ShareLink(items: shareURLs) {
                Label("export.share", systemImage: "square.and.arrow.up")
            }
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    // MARK: - 执行

    private func computeLiveAvailability() {
        hasLiveContent = frames.contains { frame in
            guard let photoID = frame.photoID,
                  let record = try? library.photoStore.photo(id: photoID) else { return false }
            return record.liveVideoName != nil
        }
    }

    private func run() async {
        isRunning = true
        report = nil
        shareURLs = []
        defer { isRunning = false }
        let exporter = library.makeExporter()
        do {
            switch format {
            case .rendered:
                report = try await exporter.export(rollID: rollID, source: .rendered)
            case .original:
                report = try await exporter.export(rollID: rollID, source: .original)
            case .livePhoto:
                report = try await exporter.exportLivePhotos(rollID: rollID)
            case .noteLayout:
                shareURLs = try await renderNoteLayout()
            case .loopMP4:
                shareURLs = try await renderLoopMP4()
            case .frameBorder:
                break  // 即将推出（行已禁用，不可达）
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func retryFailed(_ report: RollExportReport) async {
        isRunning = true
        defer { isRunning = false }
        do {
            self.report = try await library.makeExporter().retryFailed(of: report)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 含文字版式 / 循环 MP4 产物

    /// 版式输入：画格序，照片取成片全分辨率（CGImage 惰性解码），旁注原文。
    private func noteItems() -> [NoteLayoutItem] {
        library.displayFrames(rollID: rollID).flatMap { frame in
            [frame.a, frame.b].compactMap { $0 }.map { sub in
                // 旁注共用存于 A 格（决策 #29）：B 格不重复带文字
                NoteLayoutItem(seq: sub.seq, image: noteImage(for: sub),
                               note: sub.halfSlot == "B" ? nil : sub.note)
            }
        }
    }

    private func noteImage(for frame: Frame) -> CGImage? {
        guard let name = frame.renderedPath else { return nil }
        let url = library.rollStore.renderedDirectory.appendingPathComponent(name)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func renderNoteLayout() async throws -> [URL] {
        let items = noteItems()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifc-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        switch noteStyle {
        case .longImage:
            let data = try NoteExportRenderer.renderLongImage(items: items)
            let url = dir.appendingPathComponent("notes-long.png")
            try data.write(to: url, options: .atomic)
            return [url]
        case .multiPage:
            let url = dir.appendingPathComponent("notes.pdf")
            try NoteExportRenderer.renderPDF(items: items, to: url)
            return [url]
        }
    }

    /// 社交轨：每个实况帧一条 3 秒无缝循环 MP4（静音；经系统分享面板导出）。
    private func renderLoopMP4() async throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifc-loop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var urls: [URL] = []
        for frame in frames where frame.photoID != nil {
            guard let photoID = frame.photoID,
                  let record = try? library.photoStore.photo(id: photoID),
                  let videoURL = library.photoStore.liveVideoURL(for: record) else { continue }
            let out = dir.appendingPathComponent("loop-\(frame.seq)\(frame.halfSlot ?? "").mp4")
            try await LiveLoopVideoMaker.makeLoopingMP4(sourceURL: videoURL, outputURL: out)
            urls.append(out)
        }
        if urls.isEmpty { throw RollExportError.noRenderedFrames }
        return urls
    }
}
