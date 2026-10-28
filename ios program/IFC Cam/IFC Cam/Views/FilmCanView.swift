import SwiftUI

/// 统一暗盒尺寸与出片口锚点；拍摄卷使用 G2 原创纸标，真实导入卷使用对应产品外观。
struct FilmCanView: View {
    static let aspect: CGFloat = 1.9

    @Environment(\.locale) private var locale

    let stock: FilmStock
    let nameOverride: String?
    let capacity: Int
    let width: CGFloat

    init(
        stock: FilmStock,
        nameOverride: String? = nil,
        capacity: Int = 36,
        width: CGFloat
    ) {
        self.stock = stock
        self.nameOverride = nameOverride
        self.capacity = capacity
        self.width = width
    }

    var body: some View {
        Group {
            if let spec = stock.realFilmSpec {
                RealFilmCanArtwork(spec: spec, width: width)
            } else {
                G2FilmCanArtwork(
                    stock: stock,
                    name: nameOverride ?? String(localized: "film.can.name \(stock.paperName)", locale: locale),
                    width: width
                )
            }
        }
    }
}

/// 向右甩出的片头：左端连出片口，带身右伸、尾端自然下垂，两排齿孔。
struct FilmLeaderView: View {
    var body: some View {
        FilmLeaderShape()
            .fill(
                LinearGradient(
                    colors: [Color(ifcHex: "14110E"), Color(ifcHex: "3A2E22"), Color(ifcHex: "1E1915")],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                style: FillStyle(eoFill: true)
            )
            .shadow(color: .black.opacity(0.35), radius: 1.2, x: 0.8, y: 1.2)
            .accessibilityHidden(true)
    }
}

private struct FilmLeaderShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height

        var path = Path()
        path.move(to: CGPoint(x: 0, y: h * 0.10))
        path.addLine(to: CGPoint(x: w * 0.52, y: h * 0.02))
        path.addCurve(
            to: CGPoint(x: w * 0.96, y: h * 0.34),
            control1: CGPoint(x: w * 0.82, y: h * 0.0),
            control2: CGPoint(x: w * 0.95, y: h * 0.12)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.84, y: h * 0.52),
            control: CGPoint(x: w * 0.99, y: h * 0.45)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.44, y: h * 0.32),
            control1: CGPoint(x: w * 0.72, y: h * 0.44),
            control2: CGPoint(x: w * 0.58, y: h * 0.34)
        )
        path.addLine(to: CGPoint(x: 0, y: h * 0.42))
        path.closeSubpath()

        // 齿孔：带身上下两排
        let holeWidth = w * 0.055
        let holeHeight = h * 0.10
        for index in 0..<4 {
            let x = w * 0.10 + CGFloat(index) * w * 0.13
            path.addRect(CGRect(x: x, y: h * 0.07, width: holeWidth, height: holeHeight))
            path.addRect(CGRect(x: x, y: h * 0.30, width: holeWidth, height: holeHeight))
        }
        return path
    }
}

extension Color {
    init(ifcHex hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var rgb: UInt64 = 0
        Scanner(string: value).scanHexInt64(&rgb)
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

#Preview("纸标罐") {
    HStack(spacing: 24) {
        ForEach(FilmStock.freeStocks) { stock in
            FilmCanView(stock: stock, width: 62)
        }
    }
    .padding(24)
    .background(Color(ifcHex: "F8F4E9"))
}

#Preview("选卷罐 · 暗房") {
    HStack(spacing: 24) {
        ForEach(FilmStock.freeStocks) { stock in
            FilmCanView(stock: stock, width: 76)
        }
    }
    .padding(24)
    .background(Color(ifcHex: "121212"))
    .environment(\.colorScheme, .dark)
}

#Preview("片头") {
    FilmLeaderView()
        .frame(width: 40, height: 26)
        .padding(24)
        .background(Color(ifcHex: "F3EBDA"))
}
