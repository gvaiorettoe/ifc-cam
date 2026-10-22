//
//  ShelfView.swift
//  IFC Cam
//
//  胶卷册列表页（§3.4）：三标签（拍摄中/已成片/导入卷）+ 搜索 + 架子/列表切换，
//  底部「＋导入真实胶卷」。
//  胶卷架为整页大格子柜（5 列 × 3 行一整架，格子连通一体；卷按顺序入格、空格留空），
//  罐体为圆柱纸标罐（长高比 1.71、卷名随柱面弯曲），点选先取出、片头向右甩出再导航。
//  减少动态效果跳过位移；长按多选/拖动排序（Web G1 修订 #3）仍待专项。
//  底片可见性：拍摄中/冲扫中的卷只显示卷名/日期/计数/状态（决策 #30）。
//  导入（D4/D5②/D9 + W5）：系统 PhotosPicker 免授权多选 → ImportRollSheet 表单，
//  引擎见 Store/ImportEngine.swift（排序/验证/草稿续导/负片翻正/失联占位）。
//

import PhotosUI
import SwiftUI

struct ShelfView: View {
    @Environment(RollLibrary.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var scope: ShelfScope = .shooting
    @State private var query = ""
    @State private var shelfLayout = true
    @State private var didPickInitialScope = false
    @State private var extractingRollID: Int64?
    @State private var extractionTask: Task<Void, Never>?
    /// 导入：新选图暂存中 / 待打开的表单上下文 / 杀进程续导草稿。
    @State private var importPicks: [PhotosPickerItem] = []
    @State private var importContext: ImportSheetContext?
    @State private var resumeDraft: ImportDraft?
    @State private var showResumePrompt = false

    /// 一整架的容量：5 列 × 3 行，一页就一整个大架子。
    private let cabinetCapacity = 15

    private var filtered: [Roll] {
        library.rolls(matching: query, in: scope)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("shelf.title", selection: $scope) {
                Text("shelf.tab.shooting").tag(ShelfScope.shooting)
                Text("shelf.tab.developed").tag(ShelfScope.developed)
                Text("shelf.tab.imported").tag(ShelfScope.imported)
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .background(FilmCabinetPalette(colorScheme: colorScheme).wall)
        .navigationTitle("shelf.title")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "shelf.searchPh")
        .onAppear {
            // 封卷后落地：没有在拍的卷但有已成片时直接落到「已成片」
            guard !didPickInitialScope else { return }
            didPickInitialScope = true
            if library.rolls(matching: "", in: .shooting).isEmpty,
               !library.rolls(matching: "", in: .developed).isEmpty {
                scope = .developed
            }
        }
        .onChange(of: scope) { cancelExtraction() }
        .onChange(of: query) { cancelExtraction() }
        .onDisappear(perform: cancelExtraction)
        .onChange(of: importPicks) { _, picks in
            // 选图完成：立即建草稿开表单（暂存相在表单内逐张推进，杀进程可续导）
            guard !picks.isEmpty, let engine = library.importEngine else {
                importPicks = []
                return
            }
            let defaultName = String(localized: "import.defaultName")
            if let draft = try? engine.beginDraft(
                name: defaultName,
                format: .full,
                identifiers: picks.map(\.itemIdentifier)
            ) {
                importContext = ImportSheetContext(draft: draft, picks: picks)
            }
            importPicks = []
        }
        .sheet(item: $importContext) { context in
            ImportRollSheet(context: context)
                .environment(library)
        }
        .onAppear { checkImportResume() }
        .alert("import.resumeTitle", isPresented: $showResumePrompt) {
            Button("import.resumeContinue") {
                if let resumeDraft {
                    importContext = ImportSheetContext(draft: resumeDraft, picks: nil)
                }
                resumeDraft = nil
            }
            Button("import.resumeDiscard", role: .destructive) {
                if let resumeDraft {
                    library.discardImportDraft(resumeDraft)
                }
                resumeDraft = nil
            }
        } message: {
            Text("import.resumeBody")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    cancelExtraction()
                    shelfLayout.toggle()
                } label: {
                    Label(shelfLayout ? "shelf.list" : "shelf.shelf",
                          systemImage: shelfLayout ? "list.bullet" : "square.grid.2x2")
                        .labelStyle(.iconOnly)
                }
                .accessibilityLabel(shelfLayout ? "shelf.list" : "shelf.shelf")
                .accessibilityIdentifier("shelf.layoutToggle")
            }
        }
        .safeAreaInset(edge: .bottom) {
            // 导入真实胶卷（导入即封卷、不调色；D4 容量放开至 200 张硬上限）——
            // 系统 PhotosPicker 进程外选图，无需相册授权
            PhotosPicker(
                selection: $importPicks,
                maxSelectionCount: ImportEngine.hardPhotoCap,
                matching: .images
            ) {
                Label("shelf.importRoll", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
            .disabled(library.importEngine == nil)
            .accessibilityIdentifier("shelf.importRoll")
        }
    }

    /// 杀进程续导：发现未完成草稿时给「继续 / 放弃」（同一时间至多一份）。
    private func checkImportResume() {
        guard importContext == nil, resumeDraft == nil, !showResumePrompt else { return }
        if let draft = library.pendingImportDraft {
            resumeDraft = draft
            showResumePrompt = true
        }
    }

    @ViewBuilder
    private var content: some View {
        if filtered.isEmpty {
            if query.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: "film")
                } description: {
                    Text(emptyHint)
                }
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else if shelfLayout {
            shelfCabinets
        } else {
            rollList
        }
    }

    private var emptyTitle: LocalizedStringKey {
        switch scope {
        case .shooting: "shelf.noShooting"
        case .developed: "shelf.noDeveloped"
        case .imported: "shelf.noImported"
        }
    }

    private var emptyHint: LocalizedStringKey {
        "shelf.emptyHint"
    }

    private var shelfCabinets: some View {
        ScrollView {
            VStack(spacing: 28) {
                ForEach(
                    Array(stride(from: 0, to: filtered.count, by: cabinetCapacity)),
                    id: \.self
                ) { start in
                    cabinetSection(start: start)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
    }

    private func cabinetSection(start: Int) -> some View {
        FilmCabinetGrid(columns: 5, rows: 3) { index, canWidth in
            let rollIndex = start + index
            if rollIndex < filtered.count {
                rollCell(filtered[rollIndex], canWidth: canWidth)
            } else {
                ShelfCubbyCell(stock: nil, canWidth: canWidth)
            }
        }
    }

    private func rollCell(_ roll: Roll, canWidth: CGFloat) -> some View {
        Button {
            open(roll)
        } label: {
            ShelfCubbyCell(
                stock: library.stock(for: roll),
                isImported: roll.kind == "imported",
                capacity: roll.capacity,
                canWidth: canWidth,
                isExtracting: extractingRollID == roll.id,
                title: roll.name,
                shotCount: roll.shotCount
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelf.rollLink")
    }

    private var rollList: some View {
        List(filtered, id: \.id) { roll in
            rollLink(roll) {
                RollRow(roll: roll, stock: library.stock(for: roll))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(FilmCabinetPalette(colorScheme: colorScheme).wall)
    }

    @ViewBuilder
    private func rollLink<Label: View>(_ roll: Roll, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: route(for: roll)) {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelf.rollLink")
    }

    private func route(for roll: Roll) -> AppRoute {
        roll.status == "shooting" ? .filmCamera(roll.requireID) : .rollDetail(roll.requireID)
    }

    private func open(_ roll: Roll) {
        extractionTask?.cancel()
        let destination = route(for: roll)

        guard !settings.reduceMotion, !accessibilityReduceMotion else {
            extractingRollID = roll.id
            router.path.append(destination)
            return
        }

        // 取出 + 片头右甩：带回弹的弹簧，甩到位再导航
        withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
            extractingRollID = roll.id
        }
        extractionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, extractingRollID == roll.id else { return }
            router.path.append(destination)
            extractingRollID = nil
        }
    }

    private func cancelExtraction() {
        extractionTask?.cancel()
        extractionTask = nil
        extractingRollID = nil
    }
}

/// 列表行：卷名/胶卷名、日期、计数、状态（拍摄中卷不泄露内容，决策 #30）。
private struct RollRow: View {
    @Environment(\.locale) private var locale

    let roll: Roll
    let stock: FilmStock

    var body: some View {
        HStack(spacing: 12) {
            FilmCanView(
                stock: stock,
                nameOverride: roll.kind == "imported"
                    ? String(localized: "shelf.tab.imported", locale: locale)
                    : nil,
                capacity: roll.capacity,
                width: 21
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(roll.name)
                    .font(.subheadline.weight(.medium))
                Text(stock.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // W6：导入卷无 EXIF 拍摄时间显示未知日期，不用当前日期冒充
                if let startedAt = roll.startedAt {
                    Text(startedAt, format: .dateTime.year().month().day())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("roll.dateUnknown")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                RollStatusBadge(roll: roll)
                Text("roll.shots \(roll.shotCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct RollStatusBadge: View {
    let roll: Roll

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: .capsule)
    }

    private var title: LocalizedStringKey {
        switch roll.status {
        case "shooting":
            roll.kind == "imported" ? "shelf.tab.imported" : "shelf.tab.shooting"
        case "developing":
            "film.developing"
        default:
            "shelf.tab.developed"
        }
    }

    private var background: Color {
        switch roll.status {
        case "shooting": Color.accentColor.opacity(0.15)
        case "developing": Color.orange.opacity(0.15)
        default: Color.green.opacity(0.15)
        }
    }
}

#Preview("有卷") {
    NavigationStack {
        ShelfView()
    }
    .environment(RollLibrary.preview)
    .environment(AppRouter())
    .environment(AppSettings())
}

#Preview("空 · 暗房") {
    NavigationStack {
        ShelfView()
    }
    .environment(RollLibrary.fallback())
    .environment(AppRouter())
    .environment(AppSettings())
    .environment(\.colorScheme, .dark)
}
