//
//  FilmSimSheet.swift
//  IFC Cam
//
//  普通模式胶片模拟浮层（对齐 Web normal.js openFilmSheet）：
//  抓帧试片横排（缩略图 + 卷名 + 选中态），点选即换并持久化；
//  选择器无「无滤镜」项——换/去滤镜事后在详情页做（Web 端同款取舍）。
//

import SwiftUI

struct FilmSimSheet: View {
    /// 当前选中卷（高亮描边）；nil = 无滤镜。
    let selectedID: String?
    /// 打开浮层时抓取的取景帧底图；nil 时缩略图留灰底占位。
    let baseFrame: FloatImage?
    let onSelect: (FilmStock) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var previews: [String: UIImage] = [:]

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(FilmStock.allStocks) { stock in
                        Button {
                            onSelect(stock)
                            dismiss()
                        } label: {
                            VStack(spacing: 4) {
                                previewImage(for: stock)
                                    .frame(width: 86, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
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
        .presentationDetents([.height(190)])
        .task { await renderPreviews() }
    }

    private func previewImage(for stock: FilmStock) -> some View {
        Group {
            if let image = previews[stock.id] {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color(.secondarySystemFill))
                    .overlay {
                        if baseFrame != nil {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
    }

    /// 逐卷 CPU 参考管线渲染试片（与成片同一纪律）；无底图（真机未出帧）时跳过。
    private func renderPreviews() async {
        guard let baseFrame, previews.isEmpty else { return }
        let rendered = await FilmSimPreview.render(base: baseFrame, stocks: FilmStock.allStocks)
        guard !Task.isCancelled else { return }
        previews = rendered
    }
}

#Preview {
    FilmSimSheet(selectedID: "nuanyang400", baseFrame: nil) { _ in }
}
