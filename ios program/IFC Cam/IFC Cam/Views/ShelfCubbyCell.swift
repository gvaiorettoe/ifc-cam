import SwiftUI

struct FilmCabinetPalette {
    let wall: Color
    let frame: Color
    let cell: Color
    let rail: Color
    let highlight: Color
    let shadow: Color
    let accent: Color

    init(colorScheme: ColorScheme) {
        if colorScheme == .dark {
            wall = Color(ifcHex: "121212")
            frame = Color(ifcHex: "96754F")
            cell = Color(ifcHex: "D6C6A9")
            rail = Color(ifcHex: "C5A16D")
            highlight = Color(ifcHex: "E2C99E")
            shadow = Color(ifcHex: "0B0907")
            accent = Color(ifcHex: "E8B34B")
        } else {
            wall = Color(ifcHex: "F8F4E9")
            frame = Color(ifcHex: "D1AE7F")
            cell = Color(ifcHex: "F4EAD6")
            rail = Color(ifcHex: "D4B184")
            highlight = Color(ifcHex: "F0D8AE")
            shadow = Color(ifcHex: "775C3D")
            accent = Color(ifcHex: "8A6A2F")
        }
    }
}

private enum CabinetLayout {
    static let topFrame: CGFloat = 5
    static let cavityVerticalSpace: CGFloat = 20
    static let frontPanelHeight: CGFloat = 30
    static let extraHeight = topFrame + cavityVerticalSpace + frontPanelHeight
}

/// 整页大架子：固定列 × 行一整架，外框与隔板连通一体（格子之间不断开）。
/// 卷按顺序放进格子，没放的就是空格。每格宽 = 罐宽 + 18，保留真实货架的两侧空隙。
struct FilmCabinetGrid<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let columns: Int
    let rows: Int
    /// 罐宽上限（宽屏不再放大，架子整体居中）。
    var maxCanWidth: CGFloat = 84
    @ViewBuilder var cell: (Int, CGFloat) -> Content

    private let frameThickness: CGFloat = 6
    private let dividerThickness: CGFloat = 6

    /// 由可用宽度推导的整架尺寸（纯值计算，可单测）。
    struct Metrics {
        let canWidth: CGFloat
        let cellWidth: CGFloat
        let cellHeight: CGFloat
        let cabinetWidth: CGFloat
        let cabinetHeight: CGFloat

        init(width: CGFloat, columns: Int, rows: Int, maxCanWidth: CGFloat, frame: CGFloat, divider: CGFloat) {
            let innerWidth = width - frame * 2
            let rawCellWidth = (innerWidth - divider * CGFloat(columns - 1)) / CGFloat(columns)
            canWidth = min(rawCellWidth - 18, maxCanWidth)
            cellWidth = canWidth + 18
            // 加高前层板，让两行文字在木面中央留出清晰的上下边距。
            cellHeight = canWidth * FilmCanView.aspect + CabinetLayout.extraHeight
            cabinetWidth = frame * 2 + cellWidth * CGFloat(columns) + divider * CGFloat(columns - 1)
            cabinetHeight = frame * 2 + cellHeight * CGFloat(rows) + divider * CGFloat(rows - 1)
        }
    }

    var body: some View {
        let palette = FilmCabinetPalette(colorScheme: colorScheme)

        GeometryReader { proxy in
            let metrics = Metrics(
                width: proxy.size.width,
                columns: columns,
                rows: rows,
                maxCanWidth: maxCanWidth,
                frame: frameThickness,
                divider: dividerThickness
            )

            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    if row > 0 { rail(palette, horizontal: true) }
                    HStack(spacing: 0) {
                        ForEach(0..<columns, id: \.self) { column in
                            if column > 0 { rail(palette, horizontal: false) }
                            cell(row * columns + column, metrics.canWidth)
                                .frame(width: metrics.cellWidth, height: metrics.cellHeight)
                        }
                    }
                }
            }
            .padding(frameThickness)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        LinearGradient(
                            colors: [palette.highlight.opacity(0.9), palette.frame],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(palette.shadow.opacity(0.35), lineWidth: 0.8)
            }
            .frame(width: metrics.cabinetWidth, height: metrics.cabinetHeight)
            .frame(maxWidth: .infinity, alignment: .top)
            .shadow(color: palette.shadow.opacity(0.3), radius: 6, x: 0, y: 4)
            .background {
                Color.clear.preference(key: CabinetHeightKey.self, value: metrics.cabinetHeight)
            }
        }
        .onPreferenceChange(CabinetHeightKey.self) { measuredHeight = $0 }
        .frame(height: measuredHeight)
    }

    @State private var measuredHeight: CGFloat = 480

    @ViewBuilder
    private func rail(_ palette: FilmCabinetPalette, horizontal: Bool) -> some View {
        let gradient = LinearGradient(stops: [
            .init(color: palette.highlight, location: 0),
            .init(color: palette.rail, location: 0.24),
            .init(color: palette.frame, location: 1),
        ], startPoint: horizontal ? .top : .leading, endPoint: horizontal ? .bottom : .trailing)
        if horizontal {
            Rectangle().fill(gradient).frame(height: dividerThickness)
        } else {
            Rectangle().fill(gradient).frame(width: dividerThickness)
        }
    }
}

private struct CabinetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 480
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 格子柜单元格：罐体在凹格中，卷名和计数写在连续木架的前层板上。
/// 空格仍有完整的凹格和空白层板，木框在每行列之间连成一体。
struct ShelfCubbyCell: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale

    let stock: FilmStock?
    let isImported: Bool
    let capacity: Int
    let canWidth: CGFloat
    let isExtracting: Bool
    let title: String?
    let shotCount: Int?

    init(
        stock: FilmStock?,
        isImported: Bool = false,
        capacity: Int = 36,
        canWidth: CGFloat,
        isExtracting: Bool = false,
        title: String? = nil,
        shotCount: Int? = nil
    ) {
        self.stock = stock
        self.isImported = isImported
        self.capacity = capacity
        self.canWidth = canWidth
        self.isExtracting = isExtracting
        self.title = title
        self.shotCount = shotCount
    }

    var body: some View {
        let palette = FilmCabinetPalette(colorScheme: colorScheme)
        let canHeight = canWidth * FilmCanView.aspect
        let cellWidth = canWidth + 18
        let cavityHeight = canHeight + CabinetLayout.cavityVerticalSpace

        VStack(spacing: 0) {
            // 先露 5pt 木框，再内缩一个凹格；上下左右都能看到柜体厚度。
            cavity(palette: palette, canHeight: canHeight)
                .frame(width: cellWidth - 10, height: cavityHeight)
                .frame(width: cellWidth, height: cavityHeight + CabinetLayout.topFrame, alignment: .bottom)

            // 木层板正面承载两行居中文字，并保留明显的上下留白。
            frontPanel(palette: palette)
                .frame(width: cellWidth, height: CabinetLayout.frontPanelHeight)
        }
        .frame(width: cellWidth, height: canHeight + CabinetLayout.extraHeight)
        .background(woodFace(palette))
        .accessibilityHidden(true)
    }

    private func cavity(palette: FilmCabinetPalette, canHeight: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(LinearGradient(stops: [
                    .init(color: palette.shadow.opacity(0.22), location: 0),
                    .init(color: palette.cell, location: 0.22),
                    .init(color: palette.cell.opacity(0.86), location: 1),
                ], startPoint: .top, endPoint: .bottom))

            if let stock {
                Ellipse()
                    .fill(.black.opacity(isExtracting ? 0.13 : 0.29))
                    .frame(width: canWidth * 0.92, height: 4)
                    .blur(radius: 1.1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 7)

                FilmCanView(
                    stock: stock,
                    nameOverride: isImported && stock.realFilmSpec == nil
                        ? String(localized: "shelf.tab.imported", locale: locale)
                        : nil,
                    capacity: capacity,
                    width: canWidth
                )
                .overlay(alignment: .topLeading) {
                    FilmLeaderView()
                        .frame(width: canWidth * 0.64, height: canWidth * 0.42)
                        .rotationEffect(.degrees(isExtracting ? 18 : -8), anchor: .topLeading)
                        .scaleEffect(x: isExtracting ? 1 : 0.04, anchor: .leading)
                        .opacity(isExtracting ? 1 : 0)
                        .offset(x: canWidth - 3, y: canHeight * 0.30)
                }
                .scaleEffect(isExtracting ? 1.05 : 1, anchor: .bottom)
                .offset(x: isExtracting ? 5 : 0, y: isExtracting ? -16 : 0)
            }
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.26), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 13)
        }
        .overlay(alignment: .leading) {
            LinearGradient(colors: [.black.opacity(0.16), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 8)
        }
        .overlay(alignment: .trailing) {
            LinearGradient(colors: [.clear, .black.opacity(0.11)], startPoint: .leading, endPoint: .trailing)
                .frame(width: 7)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.highlight.opacity(0.72))
                .frame(height: 2)
        }
    }

    private func frontPanel(palette: FilmCabinetPalette) -> some View {
        let ink = Color(ifcHex: "3A291A")
        return ZStack {
            LinearGradient(stops: [
                .init(color: palette.highlight, location: 0),
                .init(color: palette.rail, location: 0.25),
                .init(color: palette.frame, location: 1),
            ], startPoint: .top, endPoint: .bottom)

            if let title {
                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .multilineTextAlignment(.center)
                    if let shotCount {
                        Text("roll.shots \(shotCount)")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(ink.opacity(0.68))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(palette.highlight.opacity(0.9)).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.shadow.opacity(0.24)).frame(height: 1)
        }
    }

    private func woodFace(_ palette: FilmCabinetPalette) -> some ShapeStyle {
        LinearGradient(stops: [
            .init(color: palette.highlight, location: 0),
            .init(color: palette.rail, location: 0.26),
            .init(color: palette.frame, location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }
}

#Preview("整架 · 奶油") {
    FilmCabinetGrid(columns: 5, rows: 3) { index, canWidth in
        if index < FilmStock.freeStocks.count {
            ShelfCubbyCell(
                stock: FilmStock.freeStocks[index],
                canWidth: canWidth,
                isExtracting: index == 1,
                title: "示例卷",
                shotCount: 12
            )
        } else {
            ShelfCubbyCell(stock: nil, canWidth: canWidth)
        }
    }
    .padding(10)
    .background(FilmCabinetPalette(colorScheme: .light).wall)
}

#Preview("整架 · 暗房") {
    FilmCabinetGrid(columns: 5, rows: 3) { index, canWidth in
        if index < FilmStock.freeStocks.count {
            ShelfCubbyCell(
                stock: FilmStock.freeStocks[index],
                canWidth: canWidth,
                title: "示例卷",
                shotCount: 36
            )
        } else {
            ShelfCubbyCell(stock: nil, canWidth: canWidth)
        }
    }
    .padding(10)
    .background(FilmCabinetPalette(colorScheme: .dark).wall)
    .environment(\.colorScheme, .dark)
}
