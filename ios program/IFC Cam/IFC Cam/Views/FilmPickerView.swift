//
//  FilmPickerView.swift
//  IFC Cam
//
//  选卷页（§3.2 第 1 步）：胶卷罐横滑（3 款免费 + 自定义占位），
//  选中放大 + 特性说明卡 → 画幅选择（135画幅/半格相机，装卷时预设）→「装入相机」。
//  选卷界面锁竖屏（§5.1）——待接入方向锁定（需 AppDelegate/Scene 配置）。
//  胶卷盒拟物素材为后续专项，骨架用占位色块。
//

import SwiftUI

struct FilmPickerView: View {
    @Environment(MockRollStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var selected: FilmStock = .nuanyang400
    @State private var format: FilmFormat = .full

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
                    let roll = store.loadFilm(selected, format: format)
                    router.path.append(AppRoute.filmCamera(roll.id))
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
                ForEach(FilmStock.freeStocks) { stock in
                    Button {
                        withAnimation(.spring(duration: 0.3)) {
                            selected = stock
                        }
                    } label: {
                        FilmCanPlaceholder(stock: stock, isSelected: stock == selected)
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

/// 胶卷罐占位（拟物素材专项后续；统一透视/光源/罐体比例届时落地）。
private struct FilmCanPlaceholder: View {
    let stock: FilmStock
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(hue: stock.hue, saturation: stock.hue == 0 ? 0 : 0.5, brightness: 0.8).gradient)
                .frame(width: 72, height: 96)
                .overlay {
                    VStack {
                        Text("film.iso \(stock.iso)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .shadow(radius: 1)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                }
                .scaleEffect(isSelected ? 1.12 : 1.0)
            Text(stock.displayName)
                .font(.caption)
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
    }
}

#Preview {
    NavigationStack {
        FilmPickerView()
    }
    .environment(MockRollStore())
    .environment(AppRouter())
    .environment(AppSettings())
}
