import SwiftUI

struct RealFilmCanArtwork: View {
    let spec: RealFilmSpec
    let width: CGFloat

    private var height: CGFloat { width * FilmCanView.aspect }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: width * 0.035)
                .fill(RealCanMetal.body)
                .frame(width: width * 0.96, height: height * 0.86)
                .position(x: width * 0.5, y: height * 0.535)

            RealFilmLabel(spec: spec)
                .frame(width: width * 0.89, height: height * 0.70)
                .position(x: width * 0.5, y: height * 0.51)

            LinearGradient(stops: [
                .init(color: .black.opacity(0.25), location: 0),
                .init(color: .clear, location: 0.17),
                .init(color: .white.opacity(0.16), location: 0.36),
                .init(color: .clear, location: 0.60),
                .init(color: .black.opacity(0.27), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
                .frame(width: width * 0.89, height: height * 0.70)
                .position(x: width * 0.5, y: height * 0.51)

            RoundedRectangle(cornerRadius: width * 0.025)
                .fill(RealCanMetal.rim)
                .frame(width: width * 0.22, height: height * 0.083)
                .position(x: width * 0.5, y: height * 0.057)
            Ellipse()
                .fill(RealCanMetal.top)
                .frame(width: width * 0.22, height: height * 0.027)
                .position(x: width * 0.5, y: height * 0.019)
            Ellipse()
                .stroke(.black.opacity(0.65), lineWidth: max(0.35, width * 0.007))
                .frame(width: width * 0.12, height: height * 0.014)
                .position(x: width * 0.5, y: height * 0.018)

            RealCanCap()
                .frame(width: width, height: height * 0.056)
                .position(x: width * 0.5, y: height * 0.115)
            RealCanCap()
                .frame(width: width, height: height * 0.058)
                .position(x: width * 0.5, y: height * 0.965)

            RoundedRectangle(cornerRadius: 0.8)
                .fill(Color(ifcHex: "0C0D0D"))
                .frame(width: max(1.6, width * 0.025), height: height * 0.105)
                .position(x: width * 0.986, y: height * 0.36)
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.25), radius: width * 0.038, x: width * 0.018, y: width * 0.04)
        .accessibilityHidden(true)
    }
}

private enum RealCanMetal {
    static let body = LinearGradient(
        colors: [Color(ifcHex: "0B0C0C"), Color(ifcHex: "454948"), Color(ifcHex: "191C1B")],
        startPoint: .leading, endPoint: .trailing
    )
    static let rim = LinearGradient(
        colors: [Color(ifcHex: "111313"), Color(ifcHex: "666B69"), Color(ifcHex: "141716")],
        startPoint: .leading, endPoint: .trailing
    )
    static let top = LinearGradient(
        colors: [Color(ifcHex: "171A19"), Color(ifcHex: "777D79"), Color(ifcHex: "1B1E1D")],
        startPoint: .leading, endPoint: .trailing
    )
}

private struct RealCanCap: View {
    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height
            ZStack {
                RoundedRectangle(cornerRadius: h * 0.17)
                    .fill(RealCanMetal.rim)
                    .frame(height: h * 0.56)
                Ellipse()
                    .fill(RealCanMetal.top)
                    .frame(height: h * 0.46)
                    .offset(y: -h * 0.18)
                Ellipse()
                    .stroke(.white.opacity(0.16), lineWidth: 0.45)
                    .frame(height: h * 0.38)
                    .offset(y: -h * 0.20)
            }
        }
    }
}

private struct RealFilmLabel: View {
    let spec: RealFilmSpec

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                background(width: w, height: h)
                HStack(spacing: h * 0.018) {
                    brand
                        .frame(width: h * 0.25, alignment: .leading)
                    Rectangle()
                        .fill(ink.opacity(0.55))
                        .frame(width: max(0.5, h * 0.003), height: w * 0.70)
                    VStack(alignment: .leading, spacing: h * 0.012) {
                        Text(family)
                            .font(.system(size: h * 0.042, weight: .semibold))
                            .tracking(h * 0.004)
                        Text(product)
                            .font(.system(size: h * 0.080, weight: .heavy, design: .rounded))
                            .minimumScaleFactor(0.55)
                            .lineLimit(1)
                        Text(filmType)
                            .font(.system(size: h * 0.035, weight: .medium))
                            .tracking(h * 0.003)
                    }
                    .frame(width: h * 0.41, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(String(spec.stock.iso))
                        .font(.system(size: h * 0.15, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
                .foregroundStyle(ink)
                .padding(.horizontal, h * 0.025)
                .frame(width: h, height: w)
                .rotationEffect(.degrees(-90))
                .frame(width: w, height: h)

                Text("135 · \(spec.exposures) EXP · \(spec.process)")
                    .font(.system(size: max(3, w * 0.067), weight: .semibold))
                    .foregroundStyle(ink.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .rotationEffect(.degrees(-90))
                    .position(x: w * 0.94, y: h * 0.50)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .overlay(Rectangle().stroke(.black.opacity(0.18), lineWidth: 0.35))
    }

    private var brand: some View {
        Group {
            if spec.id.hasPrefix("kodak") {
                Text("Kodak")
                    .font(.custom("Georgia-BoldItalic", size: 42))
                    .minimumScaleFactor(0.12)
                    .lineLimit(1)
            } else {
                Text("FUJIFILM")
                    .font(.system(size: 42, weight: .heavy))
                    .minimumScaleFactor(0.12)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var product: String {
        switch spec.artwork {
        case .kodakGold: "GOLD"
        case .kodakColorPlus: "COLORPLUS"
        case .kodakUltraMax: "ULTRAMAX"
        case .kodakPortra: "PORTRA"
        case .kodakEktar: "EKTAR"
        case .kodakEktachrome: "EKTACHROME"
        case .fujiC200: "FUJICOLOR"
        case .fujiSuperia: "SUPERIA X-TRA"
        case .fujiPro400H: "PRO 400H"
        case .fujiVelvia: "VELVIA"
        case .fujiProvia: "PROVIA 100F"
        case .fujiQuickSnap: "QUICKSNAP"
        }
    }

    private var family: String {
        switch spec.artwork {
        case .kodakPortra, .kodakEktar, .kodakEktachrome: "PROFESSIONAL"
        case .fujiVelvia, .fujiProvia: "FUJICHROME"
        case .fujiQuickSnap: "FLASH 400 · 27"
        default: "35MM COLOR FILM"
        }
    }

    private var filmType: String {
        spec.kind == .negative ? "COLOR NEGATIVE FILM" : "COLOR TRANSPARENCY FILM"
    }

    private var ink: Color {
        switch spec.artwork {
        case .kodakGold, .kodakColorPlus: Color(ifcHex: "B52324")
        case .kodakUltraMax: Color(ifcHex: "F4D44D")
        case .kodakPortra: Color(ifcHex: "6F1D2C")
        case .kodakEktar: Color(ifcHex: "E73332")
        case .kodakEktachrome: Color(ifcHex: "F6E6B8")
        case .fujiC200, .fujiSuperia: Color(ifcHex: "F5F4E8")
        case .fujiPro400H: Color(ifcHex: "174E3B")
        case .fujiVelvia: Color(ifcHex: "F3E7F0")
        case .fujiProvia: Color(ifcHex: "F2F0E7")
        case .fujiQuickSnap: Color(ifcHex: "F6F4E9")
        }
    }

    @ViewBuilder
    private func background(width w: CGFloat, height h: CGFloat) -> some View {
        switch spec.artwork {
        case .kodakGold:
            labelBase("E9B928", secondary: "F8D96A", w: w, h: h)
        case .kodakColorPlus:
            labelBase("F0C52E", secondary: "E84B32", w: w, h: h)
        case .kodakUltraMax:
            labelBase("21528A", secondary: "17385E", w: w, h: h)
        case .kodakPortra:
            labelBase("E9D7B8", secondary: "F4E9D4", w: w, h: h)
        case .kodakEktar:
            labelBase("20242B", secondary: "343943", w: w, h: h)
        case .kodakEktachrome:
            labelBase("234A87", secondary: "D3A72C", w: w, h: h)
        case .fujiC200:
            labelBase("177346", secondary: "74A63D", w: w, h: h)
        case .fujiSuperia:
            labelBase("176B43", secondary: "B8C8B4", w: w, h: h)
        case .fujiPro400H:
            labelBase("E0E6D9", secondary: "9EBBA8", w: w, h: h)
        case .fujiVelvia:
            labelBase("61345F", secondary: "26704D", w: w, h: h)
        case .fujiProvia:
            labelBase("315F77", secondary: "769C7D", w: w, h: h)
        case .fujiQuickSnap:
            labelBase("19874E", secondary: "F1F1E7", w: w, h: h)
        }
    }

    private func labelBase(_ base: String, secondary: String, w: CGFloat, h: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Color(ifcHex: base)
            Rectangle()
                .fill(Color(ifcHex: secondary))
                .frame(width: w, height: h * 0.14)
            Rectangle()
                .fill(Color(ifcHex: secondary).opacity(0.85))
                .frame(width: w, height: h * 0.055)
                .offset(y: h * 0.91)
        }
    }
}

#Preview("真实胶卷暗盒") {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 24)], spacing: 24) {
            ForEach(RealFilmCatalog.all) { spec in
                VStack {
                    RealFilmCanArtwork(spec: spec, width: 64)
                    Text(spec.stock.displayName)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(24)
    }
    .background(Color(ifcHex: "F4EAD6"))
}
