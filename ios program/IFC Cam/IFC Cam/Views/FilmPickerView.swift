//
//  FilmPickerView.swift
//  IFC Cam
//
//  选卷页（§3.2 第 1 步）：胶卷罐横滑（3 款免费 + 自定义占位），
//  选中放大 + 特性说明卡 → 画幅选择（135画幅/半格相机，装卷时预设）→「装入相机」。
//  选卷界面锁竖屏（§5.1）——待接入方向锁定（需 AppDelegate/Scene 配置）。
//  横滑罐与胶卷架共用 FilmCanView 矢量纸标罐；其余原生选卷结构保持不变。
//

import SwiftUI

struct FilmPickerView: View {
    @Environment(RollLibrary.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var selected: FilmStock = .nuanyang400
    @State private var format: FilmFormat = {
        #if DEBUG
        // 验收用例钩子（iOS 27 分段控件 XCUITest 点按不可靠）：
        // 启动参数 -picker.format twin 经 NSArgumentDomain 直读，以半格装入（仅 DEBUG 生效）。
        if UserDefaults.standard.string(forKey: "picker.format") == "twin" {
            return .twin
        }
        #endif
        return .full
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("picker.hint")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                stockCarousel

                stockDetailCard

                formatSection

                Button {
                    if let roll = try? library.loadFilm(selected, format: format) {
                        router.path.append(AppRoute.filmCamera(roll.requireID))
                    }
                } label: {
                    Text("picker.load")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("picker.load")

                mineSection
            }
            .padding()
        }
        .background(Color(.systemBackground))
        .navigationTitle("picker.title")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 胶卷罐横滑

    private var stockCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(FilmStock.allStocks) { stock in
                    Button {
                        let animation: Animation? = settings.reduceMotion || accessibilityReduceMotion
                            ? nil
                            : .spring(duration: 0.3)
                        withAnimation(animation) {
                            selected = stock
                        }
                    } label: {
                        FilmCanChoice(stock: stock, isSelected: stock == selected)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
    }

    // MARK: - 特性说明卡

    private var stockDetailCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selected.displayName)
                    .font(.headline)
                Spacer()
                Text("film.iso \(selected.iso)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(LocalizedStringKey(selected.descriptionKey))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
        .animation(.spring(duration: 0.3), value: selected)
    }

    // MARK: - 画幅（装卷时预设；拍摄中可在完整画格之间切换，§5.3）

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("picker.formatTitle")
                .font(.headline)
            Picker("picker.formatTitle", selection: $format) {
                Text("format.full").tag(FilmFormat.full)
                Text("format.twin").tag(FilmFormat.twin)
            }
            .pickerStyle(.segmented)
            Text(format == .full ? "format.fullDesc" : "format.twinDesc")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 我的（自定义 .cube 占位；导入与适配优化待接入 LUT 管线，§3.3）

    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("picker.mine")
                .font(.headline)
            ForEach(library.rewoundRolls, id: \.requireID) { roll in
                Button {
                    if (try? library.reloadRewoundRoll(rollID: roll.requireID)) != nil {
                        router.path.append(AppRoute.filmCamera(roll.requireID))
                    }
                } label: {
                    HStack(spacing: 12) {
                        FilmCanView(stock: library.stock(for: roll), width: 44)
                        VStack(alignment: .leading) {
                            Text(roll.name).font(.subheadline.weight(.semibold))
                            Text("film.reloadRewound").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .padding(10)
                    .background(Color(.tertiarySystemBackground), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("picker.rewound.\(roll.requireID)")
            }
            HStack(spacing: 12) {
                Image(systemName: "plus.rectangle.on.rectangle")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("picker.importCube")
                        .font(.subheadline)
                    Text("picker.customPlaceholder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemBackground), in: .rect(cornerRadius: 16))
            .opacity(0.7)
        }
    }
}

struct FilmCanChoice: View {
    let stock: FilmStock
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 8) {
            FilmCanView(stock: stock, width: 76)
                .scaleEffect(isSelected ? 1.08 : 1)
                .padding(6)
            Text(stock.displayName)
                .font(.caption)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 104)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("film.choice.\(stock.id)")
    }
}

#Preview {
    NavigationStack {
        FilmPickerView()
    }
    .environment(RollLibrary.fallback())
    .environment(AppRouter())
    .environment(AppSettings())
}
