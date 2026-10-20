//
//  ShelfView.swift
//  IFC Cam
//
//  胶卷册列表页（§3.4）：三标签（拍摄中/已成片/导入卷）+ 搜索 + 架子/列表切换，
//  底部「＋导入真实胶卷」。
//  胶卷架现代拟物（实体胶卷盒/层板/片头）为后续专项，骨架的「架子」视图
//  仅做语义化网格占位；长按多选/拖动排序（Web G1 修订 #3）待专项。
//  底片可见性：拍摄中/冲扫中的卷只显示卷名/日期/计数/状态（决策 #30）。
//

import SwiftUI

struct ShelfView: View {
    @Environment(MockRollStore.self) private var store
    @State private var scope: ShelfScope = .shooting
    @State private var query = ""
    @State private var shelfLayout = true
    @State private var didPickInitialScope = false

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
        .background(Color(.systemBackground))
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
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

    /// 架子视图占位（拟物专项后续：实体胶卷盒素材 + 层板 + 片头）。
    private var shelfGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 16) {
                ForEach(filtered) { roll in
                    rollLink(roll) {
                        ShelfCanPlaceholder(roll: roll)
                    }
                }
            }
            .padding()
        }
    }

    private var rollList: some View {
        List(filtered) { roll in
            rollLink(roll) {
                RollRow(roll: roll)
            }
        }
        .listStyle(.plain)
    }

    /// 拍摄中的卷点按回到拍摄页继续拍；已封卷/导入卷进入卷内拉卷。
    @ViewBuilder
    private func rollLink<Label: View>(_ roll: MockRoll, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: roll.status == .shooting ? AppRoute.filmCamera(roll.id) : .rollDetail(roll.id)) {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelf.rollLink")
    }
}

/// 架子占位格：彩色罐体 + 卷名 + 状态。
private struct ShelfCanPlaceholder: View {
    let roll: MockRoll

    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(hue: roll.film.hue, saturation: roll.film.hue == 0 ? 0 : 0.5, brightness: 0.8).gradient)
                .frame(height: 120)
                .overlay(alignment: .bottomLeading) {
                    RollStatusBadge(roll: roll)
                        .padding(6)
                }
            Text(roll.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            // 复数待 String Catalog 变体
            Text("roll.shots \(roll.shotCount)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// 列表行：卷名/胶卷名、日期、计数、状态（拍摄中卷不泄露内容，决策 #30）。
private struct RollRow: View {
    let roll: MockRoll

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(hue: roll.film.hue, saturation: roll.film.hue == 0 ? 0 : 0.5, brightness: 0.8).gradient)
                .frame(width: 36, height: 48)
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
    .environment(AppSettings())
}

#Preview("空") {
    NavigationStack {
        ShelfView()
    }
    .environment(MockRollStore())
    .environment(AppSettings())
}
