import SwiftUI

/// G2 罐体成品：纸标是独立文字层，尺寸、光源和顶盖透视在所有页面保持一致。
struct G2FilmCanArtwork: View {
    let stock: FilmStock
    let name: String
    let width: CGFloat

    private var height: CGFloat { width * FilmCanView.aspect }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 暗盒的黑色金属筒身，纸标两侧露出窄边。
            RoundedRectangle(cornerRadius: width * 0.035)
                .fill(
                    LinearGradient(stops: [
                        .init(color: Color(ifcHex: "111616"), location: 0),
                        .init(color: Color(ifcHex: "363C3B"), location: 0.22),
                        .init(color: Color(ifcHex: "343A39"), location: 0.62),
                        .init(color: Color(ifcHex: "111515"), location: 1),
                    ], startPoint: .leading, endPoint: .trailing)
                )
                .frame(width: width * 0.96, height: height * 0.86)
                .position(x: width * 0.5, y: height * 0.535)

            G2FilmPaperLabel(stock: stock, name: name)
                .frame(width: width * 0.89, height: height * 0.70)
                .position(x: width * 0.5, y: height * 0.51)

            // 纸标与筒身共用很轻的边缘暗部，不叠加硬白反光。
            LinearGradient(stops: [
                .init(color: .black.opacity(0.21), location: 0),
                .init(color: .clear, location: 0.19),
                .init(color: .white.opacity(0.045), location: 0.38),
                .init(color: .clear, location: 0.62),
                .init(color: .black.opacity(0.24), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: width * 0.89, height: height * 0.70)
            .position(x: width * 0.5, y: height * 0.51)
            .allowsHitTesting(false)

            // 卷轴是短圆柱。顶盖椭圆面遮住底部，形成真实的前后层次。
            RoundedRectangle(cornerRadius: width * 0.025)
                .fill(G2Metal.side)
                .frame(width: width * 0.22, height: height * 0.083)
                .position(x: width * 0.5, y: height * 0.057)
            Ellipse()
                .fill(G2Metal.top)
                .frame(width: width * 0.22, height: height * 0.027)
                .position(x: width * 0.5, y: height * 0.019)

            G2ThinCap(isTop: true)
                .frame(width: width, height: height * 0.056)
                .position(x: width * 0.5, y: height * 0.115)

            G2ThinCap(isTop: false)
                .frame(width: width, height: height * 0.058)
                .position(x: width * 0.5, y: height * 0.965)

            // 片头从罐右侧出片口接出，保留原有取出动画的锚点。
            RoundedRectangle(cornerRadius: 0.8)
                .fill(Color(ifcHex: "101313"))
                .frame(width: max(1.6, width * 0.025), height: height * 0.105)
                .position(x: width * 0.986, y: height * 0.36)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.23), radius: width * 0.038, x: width * 0.018, y: width * 0.04)
        .accessibilityHidden(true)
    }
}

private enum G2Metal {
    static let top = LinearGradient(
        colors: [Color(ifcHex: "171C1D"), Color(ifcHex: "555C5C"), Color(ifcHex: "1A1F20")],
        startPoint: .leading, endPoint: .trailing
    )
    static let side = LinearGradient(
        colors: [Color(ifcHex: "101516"), Color(ifcHex: "3D4545"), Color(ifcHex: "14191A")],
        startPoint: .leading, endPoint: .trailing
    )
}

private struct G2ThinCap: View {
    let isTop: Bool

    var body: some View {
        GeometryReader { geometry in
            let h = geometry.size.height
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: h * 0.17)
                    .fill(G2Metal.side)
                    .frame(height: h * 0.53)
                    .offset(y: isTop ? h * 0.39 : h * 0.12)
                Ellipse()
                    .fill(G2Metal.top)
                    .frame(height: h * 0.46)
                    .offset(y: isTop ? h * 0.16 : h * 0.39)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 六套经过实尺寸验证的横向/竖向卷标构图。其它原创卷沿用其中的版式语言。
private enum G2LabelStyle {
    case retro, cinema, fresh, mono, daylight, golden

    init(stockID: String) {
        switch stockID {
        case "jiushiguang200", "fanggu400", "liunian400", "qiannuan200": self = .retro
        case "yinmu250", "lenglan400", "yingyuan250", "wusi500": self = .cinema
        case "qingfeng400", "qingshan400", "qingxin200", "haian100": self = .fresh
        case "moji400", "jietou800": self = .mono
        case "qingri100", "manyan100", "wanxia100": self = .daylight
        default: self = .golden
        }
    }
}

private struct G2FilmPaperLabel: View {
    let stock: FilmStock
    let name: String

    private var style: G2LabelStyle { G2LabelStyle(stockID: stock.id) }

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            ZStack(alignment: .topLeading) {
                bands(width: w, height: h)

                switch style {
                case .retro:
                    iso(at: CGPoint(x: w * 0.5, y: h * 0.17), size: w * 0.35, color: "4D382B")
                    verticalName(at: CGPoint(x: w * 0.5, y: h * 0.59), width: w, height: h, color: "30251B")
                case .cinema:
                    verticalName(at: CGPoint(x: w * 0.60, y: h * 0.43), width: w, height: h, color: "F3EEDF")
                    iso(at: CGPoint(x: w * 0.52, y: h * 0.80), size: w * 0.28, color: "F5F0E4")
                case .fresh:
                    verticalName(at: CGPoint(x: w * 0.73, y: h * 0.48), width: w, height: h, color: "F6F1E2")
                    Text(String(stock.iso))
                        .font(.system(size: w * 0.21, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(ifcHex: "214532"))
                        .lineLimit(1)
                        .rotationEffect(.degrees(90))
                        .frame(width: h * 0.44, height: w * 0.26)
                        .position(x: w * 0.22, y: h * 0.52)
                case .mono:
                    verticalName(at: CGPoint(x: w * 0.5, y: h * 0.53), width: w, height: h, color: "F3F2E9")
                    iso(at: CGPoint(x: w * 0.5, y: h * 0.83), size: w * 0.28, color: "EAE7DF")
                case .daylight:
                    iso(at: CGPoint(x: w * 0.5, y: h * 0.17), size: w * 0.35, color: "244A35")
                    verticalName(at: CGPoint(x: w * 0.5, y: h * 0.60), width: w, height: h, color: "F6F6EA")
                case .golden:
                    verticalName(at: CGPoint(x: w * 0.5, y: h * 0.30), width: w, height: h, color: "263429")
                    iso(at: CGPoint(x: w * 0.5, y: h * 0.77), size: w * 0.28, color: "183D2B")
                }

                Text("IFC / 35MM")
                    .font(.system(size: max(3, w * 0.075), weight: .semibold))
                    .tracking(w * 0.004)
                    .foregroundStyle(footerColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .position(x: w * 0.5, y: h * 0.963)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .overlay(Rectangle().stroke(.black.opacity(0.12), lineWidth: 0.35))
    }

    private var footerColor: Color {
        style == .retro ? Color(ifcHex: "F7F3E8") : Color(ifcHex: "ECEBE2")
    }

    @ViewBuilder
    private func bands(width w: CGFloat, height h: CGFloat) -> some View {
        switch style {
        case .retro:
            Color(ifcHex: "BE9A69")
            band("E9DFCA", x: 0, y: 0, width: w, height: h * 0.32)
            band("B45F3B", x: 0, y: h * 0.32, width: w, height: h * 0.035)
            band("8D643E", x: 0, y: h * 0.87, width: w, height: h * 0.13)
        case .cinema:
            Color(ifcHex: "183D69")
            band("69A8AE", x: 0, y: 0, width: w * 0.23, height: h)
            band("2B6594", x: w * 0.70, y: 0, width: w * 0.30, height: h)
            band("C39C56", x: 0, y: h * 0.88, width: w, height: h * 0.12)
        case .fresh:
            Color(ifcHex: "166546")
            band("E2E8D8", x: 0, y: 0, width: w * 0.44, height: h)
            band("A45C51", x: w * 0.43, y: 0, width: w * 0.035, height: h)
            band("0E4E37", x: 0, y: h * 0.84, width: w, height: h * 0.16)
        case .mono:
            Color(ifcHex: "161A19")
            band("E9E7DD", x: 0, y: 0, width: w, height: h * 0.27)
            band("E7E7E1", x: w * 0.07, y: h * 0.39, width: w * 0.03, height: h * 0.39)
        case .daylight:
            Color(ifcHex: "1A734B")
            band("E6EDE0", x: 0, y: 0, width: w, height: h * 0.35)
            band("5BA775", x: 0, y: h * 0.75, width: w, height: h * 0.09)
        case .golden:
            Color(ifcHex: "E2AE2D")
            band("F2CE70", x: 0, y: h * 0.47, width: w, height: h * 0.19)
            band("24523A", x: 0, y: h * 0.84, width: w, height: h * 0.16)
        }
    }

    private func band(_ hex: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color(ifcHex: hex))
            .frame(width: width, height: height)
            .position(x: x + width / 2, y: y + height / 2)
    }

    private func iso(at point: CGPoint, size: CGFloat, color: String) -> some View {
        Text(String(stock.iso))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .tracking(size * 0.015)
            .foregroundStyle(Color(ifcHex: color))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .position(point)
    }

    @ViewBuilder
    private func verticalName(at point: CGPoint, width: CGFloat, height: CGFloat, color: String) -> some View {
        let characters = Array(name)
        if characters.count <= 4 {
            VStack(spacing: -width * 0.012) {
                ForEach(Array(characters.enumerated()), id: \.offset) { _, character in
                    Text(String(character))
                        .font(.system(size: min(width * 0.24, height * 0.38 / CGFloat(max(characters.count, 1))), weight: .bold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Color(ifcHex: color))
            .position(point)
        } else {
            // 较长的导入文案横向收进纸标，不裁掉可本地化名称。
            Text(name)
                .font(.system(size: width * 0.18, weight: .bold))
                .foregroundStyle(Color(ifcHex: color))
                .lineLimit(2)
                .minimumScaleFactor(0.45)
                .multilineTextAlignment(.center)
                .frame(width: width * 0.78, height: height * 0.34)
                .position(point)
        }
    }
}
