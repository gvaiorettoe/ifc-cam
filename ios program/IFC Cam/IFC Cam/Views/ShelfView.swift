//
//  ShelfView.swift
//  IFC Cam
//
//  胶卷册列表页（§3.4）：三标签（拍摄中/已成片/导入卷）+ 搜索 + 架子/列表切换，
//  底部「＋导入真实胶卷」。
//  胶卷架为整页大格子柜（5 列 × 3 行一整架，格子连通一体；卷按顺序入格、空格留空），
//  罐体使用统一圆柱比例；真实导入卷按所存型号显示对应暗盒，点选取出并甩出片头。
//  每 15 卷一页，左右滑动翻页；原生拖拽可移到当前页任意格位并持久化，保留长按删除。
//  减少动态效果跳过位移；底片可见性：拍摄中/冲扫中的卷只显示卷名/日期/计数/状态（决策 #30）。
//  导入（D4/D5②/D9 + W5）：系统 PhotosPicker 免授权多选 → ImportRollSheet 表单，
//  引擎见 Store/ImportEngine.swift（排序/验证/草稿续导/负片翻正/失联占位）。
//

import PhotosUI
import SwiftUI
import UIKit

struct ShelfDeletionRequest: Equatable {
    let rollID: Int64
    let rollName: String
}

enum ShelfPaging {
    static func pageCount(for itemCount: Int, capacity: Int) -> Int {
        guard itemCount > 0, capacity > 0 else { return 1 }
        return (itemCount + capacity - 1) / capacity
    }

    static func clampedPage(_ page: Int, itemCount: Int, capacity: Int) -> Int {
        max(0, min(page, pageCount(for: itemCount, capacity: capacity) - 1))
    }
}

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
    @State private var deletingRollID: Int64?
    @State private var shelfPage = 0
    @State private var dropTarget: Int?

    /// 一整架的容量：5 列 × 3 行，一页就一整个大架子。
    private let cabinetCapacity = 15

    private var filtered: [Roll] {
        library.rolls(matching: query, in: scope)
    }

    private var pageCount: Int {
        ShelfPaging.pageCount(for: filtered.count, capacity: cabinetCapacity)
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
        .onChange(of: scope) {
            cancelExtraction()
            shelfPage = 0
            dropTarget = nil
        }
        .onChange(of: query) {
            cancelExtraction()
            shelfPage = 0
            dropTarget = nil
        }
        .onChange(of: shelfPage) {
            cancelExtraction()
            dropTarget = nil
        }
        .onChange(of: pageCount) {
            shelfPage = ShelfPaging.clampedPage(
                shelfPage,
                itemCount: filtered.count,
                capacity: cabinetCapacity
            )
        }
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
        .confirmationDialog("import.resumeTitle", isPresented: $showResumePrompt,
                            titleVisibility: .visible) {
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
                Text("shelf.importRoll")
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
        TabView(selection: $shelfPage) {
            ForEach(0..<pageCount, id: \.self) { page in
                ScrollView {
                    cabinetSection(start: page * cabinetCapacity)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                        .padding(.bottom, pageCount > 1 ? 36 : 10)
                }
                .scrollIndicators(.hidden)
                .tag(page)
                .accessibilityIdentifier("shelf.page.\(page)")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: pageCount > 1 ? .automatic : .never))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("shelf.pager")
    }

    private func cabinetSection(start: Int) -> some View {
        FilmCabinetGrid(columns: 5, rows: 3) { index, canWidth in
            let rollIndex = start + index
            if rollIndex < filtered.count {
                shelfSlot(at: rollIndex) {
                    rollCell(filtered[rollIndex], index: rollIndex, canWidth: canWidth)
                }
            } else {
                shelfSlot(at: rollIndex) {
                    ShelfCubbyCell(stock: nil, canWidth: canWidth)
                }
                .accessibilityElement()
                .accessibilityHidden(false)
                .accessibilityLabel(Text("shelf.emptySlot"))
                .accessibilityIdentifier("shelf.slot.\(rollIndex)")
            }
        }
    }

    @ViewBuilder
    private func rollCell(_ roll: Roll, index: Int, canWidth: CGFloat) -> some View {
        let cell = Button {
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
        .id(roll.id)
        .opacity(deletingRollID == roll.id ? 0 : 1)
        .scaleEffect(deletingRollID == roll.id ? 0.88 : 1)
        .offset(y: deletingRollID == roll.id ? 6 : 0)
        .allowsHitTesting(deletingRollID == nil)
        // 长按 → 删除（原生 contextMenu；冲扫中的卷不可删）
        .contextMenu {
            if roll.status != "developing" {
                Button(role: .destructive) {
                    requestDeletion(of: roll)
                } label: {
                    Label("shelf.deleteRoll", systemImage: "trash")
                }
                .accessibilityIdentifier("shelf.deleteRoll")
            }
        }

        if query.isEmpty {
            cell
                .draggable(String(roll.requireID))
                .accessibilityAction(named: Text("shelf.moveEarlier")) {
                    moveWithAccessibility(roll, from: index, to: index - 1)
                }
                .accessibilityAction(named: Text("shelf.moveLater")) {
                    moveWithAccessibility(roll, from: index, to: index + 1)
                }
                .accessibilityLabel(Text(roll.name))
                .accessibilityIdentifier("shelf.rollLink")
        } else {
            cell
                .accessibilityLabel(Text(roll.name))
                .accessibilityIdentifier("shelf.rollLink")
        }
    }

    /// 系统拖拽/放置，兼容当前 iOS 17.6 部署目标：
    /// https://developer.apple.com/documentation/swiftui/view/dropdestination(for:action:istargeted:)
    @ViewBuilder
    private func shelfSlot<Content: View>(at index: Int,
                                          @ViewBuilder content: () -> Content) -> some View {
        let slot = content()
        if query.isEmpty {
            slot
                .dropDestination(for: String.self) { items, _ in
                    performDrop(items, at: index)
                } isTargeted: { targeted in
                    updateDropTarget(targeted, at: index)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(dropTarget == index ? Color.accentColor : Color.clear, lineWidth: 2)
                }
        } else {
            slot
        }
    }

    private func performDrop(_ items: [String], at destination: Int) -> Bool {
        defer { dropTarget = nil }
        guard let payload = items.first, let rollID = Int64(payload) else { return false }
        do {
            return try library.moveRoll(rollID: rollID, to: destination, in: scope)
        } catch {
            return false
        }
    }

    private func updateDropTarget(_ targeted: Bool, at index: Int) {
        if targeted {
            guard dropTarget != index else { return }
            dropTarget = index
            IFCHaptics.selection(enabled: settings.haptics)
        } else if dropTarget == index {
            dropTarget = nil
        }
    }

    private func moveWithAccessibility(_ roll: Roll, from index: Int, to destination: Int) {
        guard destination >= 0, destination < filtered.count else { return }
        if performDrop([String(roll.requireID)], at: destination) {
            IFCHaptics.selection(enabled: settings.haptics)
        }
    }

    private var rollList: some View {
        List(filtered, id: \.id) { roll in
            rollLink(roll) {
                RollRow(roll: roll, stock: library.stock(for: roll))
            }
            // 左滑 → 红色删除（swipeActions，Apple 标准交互）；长按同样可删（contextMenu）
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if roll.status != "developing" {
                    Button(role: .destructive) {
                        requestDeletion(of: roll)
                    } label: {
                        Label("shelf.deleteRoll", systemImage: "trash")
                    }
                    .accessibilityIdentifier("shelf.deleteRow")
                }
            }
            .contextMenu {
                if roll.status != "developing" {
                    Button(role: .destructive) {
                        requestDeletion(of: roll)
                    } label: {
                        Label("shelf.deleteRoll", systemImage: "trash")
                    }
                    .accessibilityIdentifier("shelf.deleteRoll")
                }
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

    private func requestDeletion(of roll: Roll) {
        guard deletingRollID == nil else { return }
        let request = ShelfDeletionRequest(rollID: roll.requireID, rollName: roll.name)
        // contextMenu 会让 SwiftUI confirmationDialog 继承锚点；改用 UIKit 原生底部操作面板。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard deletingRollID == nil, let presenter = deletionPresenter() else { return }
            let title = String(format: String(localized: "shelf.deleteRollNamed %@"), request.rollName)
            let dialog = UIAlertController(
                title: title,
                message: String(localized: "shelf.deleteRollMessageShort"),
                preferredStyle: .actionSheet
            )
            let deleteAction = UIAlertAction(
                title: String(localized: "shelf.deleteRoll"),
                style: .destructive
            ) { _ in
                confirmDeletion(request)
            }
            deleteAction.accessibilityIdentifier = "shelf.deleteConfirm"
            dialog.addAction(deleteAction)
            dialog.addAction(UIAlertAction(title: String(localized: "common.cancel"), style: .cancel))
            // iPad（含 Mac 上的 iPad App）把 .actionSheet 呈现为 popover，按 UIKit 要求须给锚点，
            // 否则旧系统上会抛 Objective-C 异常闪退。只在 iPad 设置：iOS 26 起 iPhone 上设了锚点的
            // actionSheet 也会改成锚定弹出，而这里要保持底部操作面板（ShelfInteractionUITests 校验）。
            // 居中、无箭头的锚定写法同 SideStore PR #1525：https://github.com/SideStore/SideStore/pull/1525
            if presenter.traitCollection.userInterfaceIdiom == .pad,
               let popover = dialog.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(x: presenter.view.bounds.midX,
                                            y: presenter.view.bounds.midY,
                                            width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            presenter.present(dialog, animated: true)
        }
    }

    private func deletionPresenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              var presenter = window.rootViewController else { return nil }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return presenter
    }

    private func confirmDeletion(_ request: ShelfDeletionRequest) {
        guard library.roll(request.rollID) != nil else { return }

        // 列表保留系统删除反馈；减少动态效果时不做格子两阶段动画。
        guard shelfLayout, !settings.reduceMotion, !accessibilityReduceMotion else {
            try? library.deleteRoll(rollID: request.rollID)
            return
        }
        withAnimation(.easeIn(duration: 0.16), completionCriteria: .logicallyComplete) {
            deletingRollID = request.rollID
        } completion: {
            finishDeletion(request)
        }
    }

    private func finishDeletion(_ request: ShelfDeletionRequest) {
        guard library.roll(request.rollID) != nil else {
            deletingRollID = nil
            return
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            try? library.deleteRoll(rollID: request.rollID)
        }
        deletingRollID = nil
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
                nameOverride: roll.kind == "imported" && stock.realFilmSpec == nil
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
