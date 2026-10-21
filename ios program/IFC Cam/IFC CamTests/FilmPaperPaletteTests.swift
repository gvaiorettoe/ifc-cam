import Foundation
import Testing
@testable import IFC_Cam

@MainActor
@Suite("G2 纸标配色")
struct FilmPaperPaletteTests {
    @Test("首发三色与 Web 方案 A 完全一致")
    func launchPalettesMatchWeb() {
        #expect(FilmStock.nuanyang400.paper == FilmPaperPalette(
            base: "#EFB845", secondary: "#EFB845", ink: "#2B2118"
        ))
        #expect(FilmStock.qingri100.paper == FilmPaperPalette(
            base: "#EDF0E7", secondary: "#EDF0E7", ink: "#2E6B3F"
        ))
        #expect(FilmStock.moji400.paper == FilmPaperPalette(
            base: "#181818", secondary: "#181818", ink: "#F0ECE2"
        ))
    }

    @Test("19 卷三色合法且油墨对比度充足", arguments: FilmStock.allStocks)
    func paletteValidityAndContrast(stock: FilmStock) throws {
        let base = try rgb(stock.paper.base)
        _ = try rgb(stock.paper.secondary)
        let ink = try rgb(stock.paper.ink)
        let baseLuminance = luminance(base)
        let inkLuminance = luminance(ink)
        let contrast = (max(baseLuminance, inkLuminance) + 0.05)
            / (min(baseLuminance, inkLuminance) + 0.05)
        #expect(contrast >= 4.5, "\(stock.id) 油墨对比度仅 \(contrast):1")
    }

    @Test("纸标卷名移除重复 ISO 后缀", arguments: FilmStock.allStocks)
    func paperName(stock: FilmStock) {
        #expect(stock.paperName == String(stock.displayName.dropLast(" \(stock.iso)".count)))
        #expect(stock.paperName + " \(stock.iso)" == stock.displayName)
    }

    private func rgb(_ hex: String) throws -> [Double] {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        #expect(value.count == 6)
        let number = try #require(UInt64(value, radix: 16))
        return [
            Double((number >> 16) & 0xFF) / 255,
            Double((number >> 8) & 0xFF) / 255,
            Double(number & 0xFF) / 255,
        ]
    }

    private func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { component in
            component <= 0.04045
                ? component / 12.92
                : pow((component + 0.055) / 1.055, 2.4)
        }
        return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
    }
}
