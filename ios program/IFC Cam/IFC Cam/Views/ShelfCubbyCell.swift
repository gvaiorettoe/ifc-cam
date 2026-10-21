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
            wall = Color(ifcHex: "191714")
            frame = Color(ifcHex: "6E593D")
            cell = Color(ifcHex: "CDBB99")
            rail = Color(ifcHex: "9B805A")
            highlight = Color(ifcHex: "E6D4B2")
            shadow = Color(ifcHex: "0B0907")
            accent = Color(ifcHex: "E8B34B")
        } else {
            wall = Color(ifcHex: "F8F4E9")
            frame = Color(ifcHex: "E3CFAC")
            cell = Color(ifcHex: "F3EBDA")
            rail = Color(ifcHex: "D5BB91")
            highlight = Color(ifcHex: "FFF9EC")
            shadow = Color(ifcHex: "8C795B")
            accent = Color(ifcHex: "8A6A2F")
        }
    }
}

struct ShelfCubbyCell: View {
    @Environment(\.colorScheme) private var colorScheme

    let stock: FilmStock
    let nameKey: LocalizedStringKey?
    let capacity: Int
    let isExtracting: Bool

    init(
        stock: FilmStock,
        nameKey: LocalizedStringKey? = nil,
        capacity: Int = 36,
        isExtracting: Bool
    ) {
        self.stock = stock
        self.nameKey = nameKey
        self.capacity = capacity
        self.isExtracting = isExtracting
    }

    var body: some View {
        let palette = FilmCabinetPalette(colorScheme: colorScheme)

        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(palette.frame)

                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            colors: [palette.cell, palette.cell.opacity(0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .padding(4)

                LinearGradient(
                    colors: [.black.opacity(colorScheme == .dark ? 0.22 : 0.13), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 20)
                .padding(.horizontal, 5)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 4)

                LinearGradient(
                    colors: [.black.opacity(0.1), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 13)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)

                Ellipse()
                    .fill(.black.opacity(isExtracting ? 0.16 : 0.34))
                    .frame(width: 62, height: 5)
                    .blur(radius: 1.4)
                    .scaleEffect(isExtracting ? 0.82 : 1)
                    .position(x: proxy.size.width * 0.5, y: proxy.size.height - 9)

                ZStack {
                    FilmLeaderView()
                        .frame(width: 14, height: 48)
                        .offset(x: 36, y: 7)
                        .rotationEffect(.degrees(isExtracting ? 3 : -12), anchor: .top)
                        .scaleEffect(y: isExtracting ? 1 : 0.05, anchor: .top)
                        .opacity(isExtracting ? 1 : 0)

                    FilmCanView(
                        stock: stock,
                        nameKey: nameKey,
                        capacity: capacity,
                        size: .shelf
                    )
                    .scaleEffect(isExtracting ? 1.04 : 1, anchor: .bottom)
                }
                .offset(y: isExtracting ? -18 : 0)
                .position(x: proxy.size.width * 0.5, y: proxy.size.height - 64)

                LinearGradient(
                    colors: [palette.highlight.opacity(0.7), palette.rail],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 8)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, 3)
                .padding(.bottom, 2)

                RoundedRectangle(cornerRadius: 4)
                    .stroke(palette.highlight.opacity(0.55), lineWidth: 1)
                    .padding(1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 136)
        .shadow(color: palette.shadow.opacity(0.25), radius: 2, x: 0, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .stroke(isExtracting ? palette.accent : .clear, lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}

#Preview("格子柜") {
    HStack(spacing: 8) {
        ForEach(FilmStock.freeStocks) { stock in
            ShelfCubbyCell(
                stock: stock,
                isExtracting: stock == .qingri100
            )
        }
    }
    .padding(12)
    .background(FilmCabinetPalette(colorScheme: .light).wall)
}

#Preview("格子柜 · 暗房") {
    HStack(spacing: 8) {
        ForEach(FilmStock.freeStocks) { stock in
            ShelfCubbyCell(
                stock: stock,
                isExtracting: stock == .qingri100
            )
        }
    }
    .padding(12)
    .background(FilmCabinetPalette(colorScheme: .dark).wall)
    .environment(\.colorScheme, .dark)
}
