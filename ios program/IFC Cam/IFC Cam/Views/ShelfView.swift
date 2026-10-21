//
//  ShelfView.swift
//  IFC Cam
//
//  胶卷册列表页（§3.4）：三标签（拍摄中/已成片/导入卷）+ 搜索 + 架子/列表切换，
//  底部「＋导入真实胶卷」。
//  胶卷架采用三列浅木格子柜、矢量纸标罐与独立片头；点选先取出再按原路由导航。
//  减少动态效果跳过位移；长按多选/拖动排序（Web G1 修订 #3）仍待专项。
//  底片可见性：拍摄中/冲扫中的卷只显示卷名/日期/计数/状态（决策 #30）。
//

import SwiftUI

struct ShelfView: View {
    @Environment(MockRollStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var scope: ShelfScope = .shooting
    @State private var query = ""
    @State private var shelfLayout = true
    @State private var didPickInitialScope = false
    @State private var extractingRollID: UUID?
    @State private var extractionTask: Task<Void, Never>?

    private var filtered: [MockRoll] {
        store.rolls(matching: query, in: scope)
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
            if store.rolls(matching: "", in: .shooting).isEmpty,
               !store.rolls(matching: "", in: .developed).isEmpty {
                scope = .developed
            }
        }
        .onChange(of: scope) { cancelExtraction() }
        .onChange(of: query) { cancelExtraction() }
        .onDisappear(perform: cancelExtraction)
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
            // 导入真实胶卷（≤36 张可排序、导入即封卷、不调色，决策 #4）——入口占位，待接入 PHPicker 与档案表单
            Button {} label: {
                Label("shelf.importRoll", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
            .disabled(true)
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
            shelfGrid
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

    private var shelfColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    }

    private var shelfGrid: some View {
        ScrollView {
            LazyVGrid(columns: shelfColumns, spacing: 16) {
                ForEach(filtered) { roll in
                    rollButton(roll)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func rollButton(_ roll: MockRoll) -> some View {
        Button {
            open(roll)
        } label: {
            VStack(spacing: 8) {
                ShelfCubbyCell(
                    stock: roll.film,
                    nameKey: roll.kind == .imported ? "shelf.tab.imported" : nil,
                    capacity: roll.capacity,
                    isExtracting: extractingRollID == roll.id
                )

                VStack(spacing: 3) {
                    Text(roll.name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(roll.startedAt, format: .dateTime.year().month().day())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text("roll.shots \(roll.shotCount)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    RollStatusBadge(roll: roll)
                }
                .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelf.rollLink")
    }

    private var rollList: some View {
        List(filtered) { roll in
            rollLink(roll) {
                RollRow(roll: roll)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(FilmCabinetPalette(colorScheme: colorScheme).wall)
    }

    @ViewBuilder
    private func rollLink<Label: View>(_ roll: MockRoll, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: route(for: roll)) {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelf.rollLink")
    }

    private func route(for roll: MockRoll) -> AppRoute {
        roll.status == .shooting ? .filmCamera(roll.id) : .rollDetail(roll.id)
    }

    private func open(_ roll: MockRoll) {
        extractionTask?.cancel()
        let destination = route(for: roll)

        guard !settings.reduceMotion, !accessibilityReduceMotion else {
            extractingRollID = roll.id
            router.path.append(destination)
            return
        }

        withAnimation(.spring(response: 0.34, dampingFraction: 0.9)) {
            extractingRollID = roll.id
        }
        extractionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(360))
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
    let roll: MockRoll

    var body: some View {
        HStack(spacing: 12) {
            FilmCanView(
                stock: roll.film,
                nameKey: roll.kind == .imported ? "shelf.tab.imported" : nil,
                capacity: roll.capacity,
                size: .shelf
            )
            .scaleEffect(0.34)
            .frame(width: 25, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(roll.name)
                    .font(.subheadline.weight(.medium))
                Text(roll.film.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(roll.startedAt, format: .dateTime.year().month().day())
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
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
    let roll: MockRoll

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: .capsule)
    }

    private var title: LocalizedStringKey {
        switch roll.status {
        case .shooting:
            roll.kind == .imported ? "shelf.tab.imported" : "shelf.tab.shooting"
        case .developing:
            "film.developing"
        case .developed:
            "shelf.tab.developed"
        }
    }

    private var background: Color {
        switch roll.status {
        case .shooting: Color.accentColor.opacity(0.15)
        case .developing: Color.orange.opacity(0.15)
        case .developed: Color.green.opacity(0.15)
        }
    }
}

#Preview("有卷") {
    NavigationStack {
        ShelfView()
    }
    .environment(MockRollStore.preview)
    .environment(AppRouter())
    .environment(AppSettings())
}

#Preview("空 · 暗房") {
    NavigationStack {
        ShelfView()
    }
    .environment(MockRollStore())
    .environment(AppRouter())
    .environment(AppSettings())
    .environment(\.colorScheme, .dark)
}
