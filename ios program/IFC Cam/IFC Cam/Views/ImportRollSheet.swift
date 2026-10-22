//
//  ImportRollSheet.swift
//  IFC Cam
//
//  导入真实胶卷表单（决策 D4/D5②/D9 + W5；胶卷架底部「＋导入真实胶卷」入口）。
//  两相：
//  ① 暂存相（新选图）：逐张 loadTransferable → 引擎验证+暂存+负片判定（草稿清单逐张落盘，
//     杀进程可续导）；失败张指名列出，给重试/跳过。
//  ② 确认相：卷名（默认建议）+ 画幅（整格 36 / 半格 72 预设，容量随张数放开至 200 上限）+
//     已暂存缩略（负片带「已翻正」标）；续导草稿的占位槽给重关联/移除该格。
//  确认即「导入并封卷」（导入即封卷、不调色）；取消/放弃清理整个草稿目录。
//  版式与既有 sheet（FrameNoteSheet）同族：系统 Form + 玻璃材质为 §306 既有规范。
//

import PhotosUI
import SwiftUI

/// 导入 sheet 的打开上下文（新选图带 picks；续导为 nil）。
struct ImportSheetContext: Identifiable {
    let draft: ImportDraft
    let picks: [PhotosPickerItem]?
    var id: String { draft.id }
}

struct ImportRollSheet: View {
    let context: ImportSheetContext

    @Environment(RollLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ImportDraft
    @State private var name: String
    @State private var format: FilmFormat
    @State private var failures: [ImportItemFailure] = []
    @State private var stagingDone: Bool
    @State private var sealError: String?

    init(context: ImportSheetContext) {
        self.context = context
        let draft = context.draft
        _draft = State(initialValue: draft)
        _name = State(initialValue: draft.name)
        _format = State(initialValue: FilmFormat(rawValue: draft.format) ?? .full)
        _stagingDone = State(initialValue: context.picks == nil)
    }

    private var engine: ImportEngine? { library.importEngine }

    var body: some View {
        NavigationStack {
            Form {
                if !stagingDone {
                    stagingSection
                }
                if !failures.isEmpty {
                    failureSection
                }
                reviewSection
                itemsSection
            }
            .navigationTitle("import.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("import.cancelDraft") {
                        // 取消 = 放弃草稿（暂存文件一并清理）
                        if let engine { try? engine.deleteDraft(draft) }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("import.seal") { seal() }
                        .disabled(!draft.isComplete || !failures.isEmpty)
                        .accessibilityIdentifier("import.seal")
                }
            }
            .alert("import.sealFailedTitle", isPresented: sealErrorPresented) {
                Button("common.done") {}
            } message: {
                Text(sealError ?? "")
            }
        }
        .task { await stagePicksIfNeeded() }
    }

    // MARK: - 区块

    private var stagingSection: some View {
        Section {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("import.staging \(draft.stagedCount) \(draft.items.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var failureSection: some View {
        Section("import.failedSection") {
            ForEach(failures, id: \.slot) { failure in
                HStack {
                    Text("import.itemFailed \(failure.slot + 1)")
                        .font(.subheadline)
                    Spacer()
                    if let pick = context.picks, pick.indices.contains(failure.slot) {
                        Button("import.retry") { retry(failure.slot) }
                            .font(.caption)
                    }
                    Button("import.skip") { skip(failure.slot) }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var reviewSection: some View {
        Section {
            TextField("import.nameLabel", text: $name)
            Picker("import.formatLabel", selection: $format) {
                Text("import.formatFull").tag(FilmFormat.full)
                Text("import.formatTwin").tag(FilmFormat.twin)
            }
            .pickerStyle(.segmented)
            Text("import.photosCount \(draft.stagedCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var itemsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(draft.items) { item in
                        if item.isStaged, let displayName = item.displayFileName, let engine {
                            VStack(spacing: 2) {
                                DownsampledImageView(
                                    url: engine.draftDirectory(id: draft.id).appendingPathComponent(displayName),
                                    maxPixelSize: 132
                                )
                                .frame(width: 44, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                if item.negative {
                                    Text("import.inverted")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        } else {
                            PlaceholderSlotRow(slot: item.slot) { data, identifier in
                                reattach(slot: item.slot, data: data, identifier: identifier)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var sealErrorPresented: Binding<Bool> {
        Binding(get: { sealError != nil }, set: { if !$0 { sealError = nil } })
    }

    // MARK: - 动作

    /// 暂存相：逐张读取 picker 字节 → 引擎验证+暂存（每张落盘后清单更新，杀进程可续）。
    /// picks 与槽位按下标一一对应（beginDraft 按选择顺序建槽）。
    private func stagePicksIfNeeded() async {
        guard let picks = context.picks, !stagingDone, let engine else { return }
        for (slot, pick) in picks.enumerated() {
            do {
                guard let data = try await pick.loadTransferable(type: Data.self) else {
                    throw ImportItemFailure(slot: slot, itemIdentifier: pick.itemIdentifier, reason: "unreadable")
                }
                draft = try engine.stage(draft, slot: slot, data: data)
            } catch let failure as ImportItemFailure {
                failures.append(failure)
            } catch {
                failures.append(ImportItemFailure(slot: slot, itemIdentifier: pick.itemIdentifier, reason: "\(error)"))
            }
        }
        stagingDone = true
    }

    private func retry(_ slot: Int) {
        guard let picks = context.picks, picks.indices.contains(slot), let engine else { return }
        Task {
            do {
                guard let data = try await picks[slot].loadTransferable(type: Data.self) else {
                    throw ImportItemFailure(slot: slot, itemIdentifier: picks[slot].itemIdentifier, reason: "unreadable")
                }
                draft = try engine.stage(draft, slot: slot, data: data)
                failures.removeAll { $0.slot == slot }
            } catch {
                // 重试仍失败：保留原失败行，用户可再试或跳过
            }
        }
    }

    /// 跳过 = 该槽移除（序号封卷时才冻结，此处可压缩）。
    private func skip(_ slot: Int) {
        guard let engine, let updated = try? engine.dropSlot(draft, slot: slot) else { return }
        draft = updated
        failures.removeAll { $0.slot == slot }
    }

    /// 失联占位的重关联（D5②）：重选一张补入该槽。
    private func reattach(slot: Int, data: Data, identifier: String?) {
        guard let engine, let updated = try? engine.reattach(draft, slot: slot, data: data, newIdentifier: identifier) else { return }
        draft = updated
    }

    private func seal() {
        guard let engine else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let updated = try engine.update(
                draft,
                name: clean.isEmpty ? draft.name : clean,
                format: format
            )
            let roll = try library.finalizeImport(updated)
            library.reloadFrames(rollID: roll.requireID)
            dismiss()
        } catch {
            sealError = "\(error)"
        }
    }
}

/// 失联占位槽（D5②）：显示占位 + 重关联（单选 PhotosPicker）+ 移除该格。
private struct PlaceholderSlotRow: View {
    let slot: Int
    let onReattach: (Data, String?) -> Void

    @State private var pick: [PhotosPickerItem] = []

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.tertiarySystemFill))
                    .frame(width: 44, height: 66)
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("import.placeholder")
                .font(.caption2)
                .foregroundStyle(.secondary)
            PhotosPicker(
                selection: $pick,
                maxSelectionCount: 1,
                matching: .images
            ) {
                Text("import.reattach")
                    .font(.caption2)
            }
            .onChange(of: pick) { _, newValue in
                guard let item = newValue.first else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        onReattach(data, item.itemIdentifier)
                    }
                    pick = []
                }
            }
        }
        .frame(width: 72)
        .accessibilityIdentifier("import.placeholder.\(slot)")
    }
}
