import SwiftUI

struct FilmCanView: View {
    enum Size {
        case shelf
        case picker

        var width: CGFloat { self == .shelf ? 72 : 88 }
        var height: CGFloat { self == .shelf ? 104 : 138 }
        var editionSize: CGFloat { self == .shelf ? 5 : 7 }
        var nameSize: CGFloat { self == .shelf ? 14 : 20 }
        var isoSize: CGFloat { self == .shelf ? 10 : 13 }
        var formatSize: CGFloat { self == .shelf ? 5 : 7 }
        var nameSpacing: CGFloat { self == .shelf ? 10 : 16 }
        var ruleSpacing: CGFloat { self == .shelf ? 9 : 11 }
        var isoSpacing: CGFloat { self == .shelf ? 8 : 10 }
        var formatSpacing: CGFloat { self == .shelf ? 5 : 6 }
    }

    let stock: FilmStock
    let nameKey: LocalizedStringKey?
    let capacity: Int
    let size: Size

    init(
        stock: FilmStock,
        nameKey: LocalizedStringKey? = nil,
        capacity: Int = 36,
        size: Size = .shelf
    ) {
        self.stock = stock
        self.nameKey = nameKey
        self.capacity = capacity
        self.size = size
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let bodyWidth = width - 2
            let bodyHeight = height * 0.79
            let paperWidth = bodyWidth * 0.9
            let paperHeight = bodyHeight * 0.96

            ZStack {
                RoundedRectangle(cornerRadius: width * 0.025)
                    .fill(metalGradient(light: 0.28))
                    .frame(width: width * 0.22, height: height * 0.09)
                    .position(x: width * 0.5, y: height * 0.045)

                CanCapShape(isTop: true)
                    .fill(metalGradient(light: 0.3))
                    .frame(width: width, height: height * 0.08)
                    .position(x: width * 0.5, y: height * 0.11)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(ifcHex: "1B1B1C"))
                    .frame(width: bodyWidth, height: bodyHeight)
                    .position(x: width * 0.5, y: height * 0.535)

                paper(width: paperWidth, height: paperHeight)
                    .frame(width: paperWidth, height: paperHeight)
                    .position(x: width * 0.5, y: height * 0.535)

                CanCapShape(isTop: false)
                    .fill(metalGradient(light: 0.25))
                    .frame(width: width, height: height * 0.08)
                    .position(x: width * 0.5, y: height * 0.96)

                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(ifcHex: "11100F"))
                    .frame(width: 3, height: height * 0.11)
                    .position(x: width - 1.5, y: height * 0.38)
            }
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.25), radius: 3, x: 1.5, y: 4)
        .accessibilityHidden(true)
    }

    private func paper(width: CGFloat, height: CGFloat) -> some View {
        let ink = Color(ifcHex: stock.paper.ink)

        return ZStack {
            Color(ifcHex: stock.paper.base)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Color(ifcHex: stock.paper.secondary)
                    .frame(height: max(2, height * 0.055))
            }

            VStack(spacing: 0) {
                Text("film.can.frames \(capacity)")
                    .font(.system(size: size.editionSize, weight: .semibold))
                    .tracking(size.editionSize * 0.12)
                    .opacity(0.72)
                    .padding(.bottom, size.nameSpacing)

                paperName
                    .font(.system(size: size.nameSize, weight: .semibold, design: .serif))
                    .tracking(size.nameSize * 0.04)
                    .padding(.bottom, size.ruleSpacing)

                Rectangle()
                    .fill(ink)
                    .frame(width: width * 0.42, height: 1)
                    .opacity(0.6)
                    .padding(.bottom, size.isoSpacing)

                Text("film.iso \(stock.iso)")
                    .font(.system(size: size.isoSize, weight: .semibold))
                    .tracking(size.isoSize * 0.04)
                    .padding(.bottom, size.formatSpacing)

                Text("film.can.format")
                    .font(.system(size: size.formatSize, weight: .medium))
                    .opacity(0.76)
            }
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .frame(maxWidth: width * 0.94)

            LinearGradient(stops: [
                .init(color: .black.opacity(0.18), location: 0),
                .init(color: .clear, location: 0.22),
                .init(color: .white.opacity(0.19), location: 0.37),
                .init(color: .clear, location: 0.55),
                .init(color: .black.opacity(0.11), location: 0.85),
                .init(color: .black.opacity(0.23), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: 1))
        .overlay {
            RoundedRectangle(cornerRadius: 1)
                .stroke(.black.opacity(0.12), lineWidth: 0.7)
        }
    }

    @ViewBuilder
    private var paperName: some View {
        if let nameKey {
            Text(nameKey)
        } else {
            Text("film.can.name \(stock.paperName)")
        }
    }

    private func metalGradient(light: Double) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: Color(ifcHex: "101011"), location: 0),
            .init(color: .white.opacity(light), location: 0.36),
            .init(color: Color(ifcHex: "2A2A2B"), location: 0.7),
            .init(color: Color(ifcHex: "101011"), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }
}

struct FilmLeaderView: View {
    var body: some View {
        FilmLeaderShape()
            .fill(
                LinearGradient(
                    colors: [Color(ifcHex: "14110E"), Color(ifcHex: "322920"), Color(ifcHex: "201B17")],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                style: FillStyle(eoFill: true)
            )
            .shadow(color: .black.opacity(0.3), radius: 1.5, x: 1, y: 2)
            .accessibilityHidden(true)
    }
}

private struct CanCapShape: Shape {
    let isTop: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isTop {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.4))
            path.addCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.4),
                control1: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.minY),
                control2: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.minY)
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.6))
            path.addCurve(
                to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.6),
                control1: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY),
                control2: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.maxY)
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}

private struct FilmLeaderShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.7, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.52),
            control1: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.15),
            control2: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.34)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.maxY),
            control1: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.78),
            control2: CGPoint(x: rect.minX + rect.width * 0.92, y: rect.maxY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.maxY - 2),
            control: CGPoint(x: rect.midX, y: rect.maxY + 1)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control1: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.minY + rect.height * 0.65),
            control2: CGPoint(x: rect.minX + rect.width * 0.15, y: rect.minY + rect.height * 0.25)
        )
        path.closeSubpath()

        for index in 0..<6 {
            let y = rect.minY + 5 + CGFloat(index) * 6
            path.addRect(CGRect(x: rect.minX + 2, y: y, width: 2.2, height: 3))
            path.addRect(CGRect(x: rect.maxX - 4.2, y: y, width: 2.2, height: 3))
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
            FilmCanView(stock: stock, size: .shelf)
        }
    }
    .padding(24)
    .background(Color(ifcHex: "F8F4E9"))
}

#Preview("选卷罐 · 暗房") {
    HStack(spacing: 24) {
        ForEach(FilmStock.freeStocks) { stock in
            FilmCanView(stock: stock, size: .picker)
        }
    }
    .padding(24)
    .background(Color(ifcHex: "191714"))
    .environment(\.colorScheme, .dark)
}
