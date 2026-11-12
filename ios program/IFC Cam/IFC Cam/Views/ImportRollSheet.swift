//
//  ImportRollSheet.swift
//  IFC Cam
//
//  导入真实胶卷表单（决策 D4/D5②/D9 + W5；胶卷架底部「＋导入真实胶卷」入口）。
//  两相：
//  ① 暂存相（新选图）：逐张 loadTransferable → 引擎验证并原样暂存，失败张给重试/跳过。
//  ② 确认相：真实卷型号与暗盒 + 画幅/拍摄/冲洗档案 + 全卷或逐张手动翻正；
//     所有选择和参数随草稿落盘，续导占位槽可重关联/移除。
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
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ImportDraft
    @State private var name: String
    @State private var metadata: ImportArchiveMetadata
    @State private var failures: [ImportItemFailure] = []
    @State private var stagingDone: Bool
    @State private var sealError: String?
    @State private var isSealing = false
    @State private var inversionError: String?
    @State private var processingSlots: Set<Int> = []

    init(context: ImportSheetContext) {
        self.context = context
        let draft = context.draft
        var metadata = draft.metadata
        if draft.format == FilmFormat.twin.rawValue {
            metadata.frameSize = .twin
        }
        _draft = State(initialValue: draft)
        _name = State(initialValue: draft.name)
        _metadata = State(initialValue: metadata)
        _stagingDone = State(initialValue: context.picks == nil)
    }

    private var engine: ImportEngine? { library.importEngine }
    private var selectedStock: RealFilmSpec {
        metadata.stock ?? RealFilmCatalog.all[0]
    }
    private var canSeal: Bool {
        draft.isComplete && failures.isEmpty && stagingDone
            && metadata.hasValidDateRange && processingSlots.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if !stagingDone {
                    stagingSection
                }
                if !failures.isEmpty {
                    failureSection
                }
                stockSection
                reviewSection
                shootingSection
                developmentSection
                itemsSection
            }
            .navigationTitle("import.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if let engine { engine.deleteDraft(draft) }
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("common.back")
                    .accessibilityIdentifier("import.back")
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 对勾（见 TopBarButtons.swift）；旁白仍读「导入并封卷」
                    Button { seal() } label: { ConfirmToolbarLabel(title: "import.seal") }
                        .disabled(!canSeal || isSealing)
                        .accessibilityIdentifier("import.seal")
                }
            }
            .confirmationDialog("import.sealFailedTitle", isPresented: sealErrorPresented,
                                titleVisibility: .visible) {
                Button("common.done") {}
            } message: {
                Text(sealError ?? "")
            }
            .confirmationDialog("import.inversionFailedTitle", isPresented: inversionErrorPresented,
                                titleVisibility: .visible) {
                Button("common.done") {}
            } message: {
                Text(inversionError ?? "")
            }
            .onChange(of: metadata) { _, _ in persistForm() }
            .onChange(of: name) { _, _ in persistForm() }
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

    private var stockSection: some View {
        Section("import.stockSection") {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(RealFilmCatalog.all) { spec in
                            Button {
                                let animation: Animation? = settings.reduceMotion || accessibilityReduceMotion
                                    ? nil
                                    : .spring(duration: 0.3)
                                withAnimation(animation) {
                                    selectStock(spec)
                                }
                            } label: {
                                FilmCanChoice(stock: spec.stock, isSelected: spec.id == selectedStock.id)
                            }
                            .buttonStyle(.plain)
                            .id(spec.id)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                }
                .onAppear { proxy.scrollTo(selectedStock.id, anchor: .center) }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(selectedStock.stock.displayName)
                        .font(.headline)
                    Spacer()
                    Text("film.iso \(selectedStock.stock.iso)")
                        .foregroundStyle(.secondary)
                }
                Text(selectedStock.kind == .negative ? "import.negativeFilm" : "import.positiveFilm")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("import.stockSpecification \(selectedStock.process) \(selectedStock.exposures)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("import.stockDetail")
        }
    }

    private var reviewSection: some View {
        Section("import.rollSection") {
            TextField("import.nameLabel", text: $name)
                .accessibilityIdentifier("import.name")
            TextField("import.filmInfo", text: $metadata.filmInfo, axis: .vertical)
            Picker("import.formatLabel", selection: $metadata.frameSize) {
                ForEach(ImportFrameSize.allCases) { size in
                    Text(frameSizeTitle(size)).tag(size)
                }
            }
            .accessibilityIdentifier("import.frameSize")
            Text("import.photosCount \(draft.stagedCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var shootingSection: some View {
        Section("import.shootingSection") {
            TextField("import.camera", text: $metadata.camera)
                .accessibilityIdentifier("import.camera")
            TextField("import.lens", text: $metadata.lens)
                .accessibilityIdentifier("import.lens")
            Picker("import.meteringISO", selection: meteringISOBinding) {
                ForEach([25, 50, 64, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1600, 3200], id: \.self) { iso in
                    Text("ISO \(iso)").tag(iso)
                }
            }
            .accessibilityIdentifier("import.meteringISO")
            OptionalArchiveDateRow(title: "import.shootStart", date: $metadata.shootStartedAt)
                .accessibilityIdentifier("import.shootStart")
            OptionalArchiveDateRow(title: "import.shootEnd", date: $metadata.shootEndedAt)
                .accessibilityIdentifier("import.shootEnd")
            if !metadata.hasValidDateRange {
                Text("import.invalidDateRange")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("import.dateError")
            }
            TextField("import.shootLocation", text: $metadata.shootLocation)
                .accessibilityIdentifier("import.shootLocation")
            TextField("import.notes", text: $metadata.notes, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("import.notes")
        }
    }

    private var developmentSection: some View {
        Section("import.developmentSection") {
            Picker("import.devProcess", selection: $metadata.devProcess) {
                Text("C-41").tag("C-41")
                Text("E-6").tag("E-6")
                Text("B&W").tag("B&W")
            }
            TextField("import.devMachine", text: $metadata.devMachine)
                .accessibilityIdentifier("import.devMachine")
            TextField("import.devLab", text: $metadata.devLab)
                .accessibilityIdentifier("import.devLab")
            OptionalArchiveDateRow(title: "import.labCompletedAt", date: $metadata.labCompletedAt)
        }
    }

    private var itemsSection: some View {
        Section {
            HStack(spacing: 12) {
                Button("import.invertAll") {
                    updateInversion(slots: draft.items.filter(\.isStaged).map(\.slot), inverted: true)
                }
                .accessibilityIdentifier("import.invertAll")
                Button("import.invertNone") {
                    updateInversion(slots: draft.items.filter(\.isStaged).map(\.slot), inverted: false)
                }
                .accessibilityIdentifier("import.invertNone")
            }
            .disabled(!stagingDone || !processingSlots.isEmpty)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 16)], spacing: 18) {
                ForEach(draft.items) { item in
                    if item.isStaged, let displayName = item.displayFileName, let engine {
                        VStack(spacing: 6) {
                            ZStack {
                                DownsampledImageView(
                                    url: engine.draftDirectory(id: draft.id).appendingPathComponent(displayName),
                                    maxPixelSize: 320
                                )
                                .id("\(item.slot)-\(item.negative)")
                                .frame(width: 92, height: 116)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                if processingSlots.contains(item.slot) {
                                    ProgressView()
                                        .padding(8)
                                        .background(.regularMaterial, in: .circle)
                                }
                            }
                            Text("frame.position \(item.slot + 1)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button {
                                updateInversion(slots: [item.slot], inverted: !item.negative)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: item.negative ? "checkmark.circle.fill" : "circle")
                                    Text("import.invertShort")
                                }
                                .font(.caption)
                                .foregroundStyle(item.negative ? Color.accentColor : Color.secondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!stagingDone || !processingSlots.isEmpty)
                            .accessibilityLabel("import.invertShort")
                            .accessibilityValue(item.negative ? Text("import.inverted") : Text("import.notInverted"))
                            .accessibilityAddTraits(item.negative ? .isSelected : [])
                            .accessibilityIdentifier("import.invert.\(item.slot)")
                        }
                    } else {
                        PlaceholderSlotRow(slot: item.slot) { data, identifier in
                            reattach(slot: item.slot, data: data, identifier: identifier)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("import.photosSection")
        } footer: {
            Text("import.inversionHint")
        }
    }

    private var sealErrorPresented: Binding<Bool> {
        Binding(get: { sealError != nil }, set: { if !$0 { sealError = nil } })
    }

    private var inversionErrorPresented: Binding<Bool> {
        Binding(get: { inversionError != nil }, set: { if !$0 { inversionError = nil } })
    }

    private var meteringISOBinding: Binding<Int> {
        Binding(
            get: { metadata.meteringISO ?? selectedStock.stock.iso },
            set: { metadata.meteringISO = $0 }
        )
    }

    private func frameSizeTitle(_ size: ImportFrameSize) -> LocalizedStringKey {
        switch size {
        case .full: "import.frameSize.full"
        case .twin: "import.frameSize.twin"
        case .panoramic: "import.frameSize.panoramic"
        case .square: "import.frameSize.square"
        case .nikon: "import.frameSize.nikon"
        }
    }

    // MARK: - 动作

    /// 暂存相：逐张读取 picker 字节 → 引擎验证+暂存（每张落盘后清单更新，杀进程可续）。
    private func stagePicksIfNeeded() async {
        guard let picks = context.picks, !stagingDone, let engine else { return }
        for (slot, pick) in picks.enumerated() {
            do {
                guard let data = try await pick.loadTransferable(type: Data.self) else {
                    throw ImportItemFailure(slot: slot, itemIdentifier: pick.itemIdentifier, reason: "unreadable")
                }
                let current = draft
                draft = try await Task.detached(priority: .userInitiated) {
                    try engine.stage(current, slot: slot, data: data)
                }.value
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
                let current = draft
                draft = try await Task.detached(priority: .userInitiated) {
                    try engine.stage(current, slot: slot, data: data)
                }.value
                failures.removeAll { $0.slot == slot }
            } catch {
                // 重试仍失败：保留原失败行，用户可再试或跳过
            }
        }
    }

    private func skip(_ slot: Int) {
        guard let engine, let updated = try? engine.dropSlot(draft, slot: slot) else { return }
        draft = updated
        failures.removeAll { $0.slot == slot }
    }

    private func reattach(slot: Int, data: Data, identifier: String?) {
        guard let engine, let updated = try? engine.reattach(draft, slot: slot, data: data, newIdentifier: identifier) else { return }
        draft = updated
    }

    private func selectStock(_ spec: RealFilmSpec) {
        metadata.stockID = spec.id
        metadata.devProcess = spec.process
        metadata.meteringISO = spec.stock.iso
    }

    private func persistForm() {
        guard let engine,
              let updated = try? engine.update(draft, name: name, format: nil, metadata: metadata)
        else { return }
        draft = updated
    }

    private func updateInversion(slots: [Int], inverted: Bool) {
        guard let engine, !slots.isEmpty, processingSlots.isEmpty else { return }
        processingSlots = Set(slots)
        let current = draft
        Task {
            do {
                var updated = try await Task.detached(priority: .userInitiated) {
                    try engine.setInversion(current, slots: slots, inverted: inverted)
                }.value
                updated = try engine.update(updated, name: name, format: nil, metadata: metadata)
                draft = updated
            } catch {
                inversionError = "\(error)"
            }
            processingSlots = []
        }
    }

    private func seal() {
        guard let engine, canSeal, !isSealing else { return }
        isSealing = true
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var finalMetadata = metadata
        if finalMetadata.meteringISO == nil {
            finalMetadata.meteringISO = selectedStock.stock.iso
        }
        Task {
          defer { isSealing = false }
          do {
            let updated = try engine.update(
                draft,
                name: clean.isEmpty ? draft.name : clean,
                format: nil,
                metadata: finalMetadata
            )
            // Heavy validation and durable writes are performed off the UI actor.
            // https://github.com/groue/GRDB.swift
            let roll = try await library.finalizeImportAsync(updated)
            library.reloadFrames(rollID: roll.requireID)
            dismiss()
          } catch {
            sealError = "\(error)"
          }
        }
    }
}

struct OptionalArchiveDateRow: View {
    let title: LocalizedStringKey
    @Binding var date: Date?
    @State private var lastDate = Date.now

    var body: some View {
        Toggle(title, isOn: Binding(
            get: { date != nil },
            set: { enabled in
                if enabled {
                    date = lastDate
                } else {
                    if let date { lastDate = date }
                    date = nil
                }
            }
        ))
        if date != nil {
            DatePicker(title, selection: Binding(
                get: { date ?? lastDate },
                set: { newDate in
                    lastDate = newDate
                    date = newDate
                }
            ), displayedComponents: [.date])
            .datePickerStyle(.compact)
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
