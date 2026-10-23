//
//  FilmSimSheet.swift
//  IFC Cam
//
//  普通模式胶片模拟浮层（对齐 Web normal.js openFilmSheet）：
//  胶卷横排（罐体 + 卷名 + 选中态），点选后才启动实时滤镜预览；
//  选择器无「无滤镜」项——换/去滤镜事后在详情页做（Web 端同款取舍）。
//

import SwiftUI

struct FilmSimSheet: View {
    /// 当前选中卷（高亮描边）；nil = 无滤镜。
    let selectedID: String?
    let onSelect: (FilmStock) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(FilmStock.allStocks) { stock in
                        Button {
                            onSelect(stock)
                            dismiss()
                        } label: {
                            VStack(spacing: 8) {
                                FilmCanView(stock: stock, width: 76)
                                Text(stock.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(5)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(
                                        stock.id == selectedID ? Color.accentColor : Color.clear,
                                        lineWidth: 2
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(stock.id == selectedID ? .isSelected : [])
                        .accessibilityIdentifier("filmSim.item.\(stock.id)")
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
            .navigationTitle("camera.filmSim")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(250)])
    }
}

#Preview {
    FilmSimSheet(selectedID: "nuanyang400") { _ in }
}
