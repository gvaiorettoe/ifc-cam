import Foundation
import Testing
@testable import IFC_Cam

@Suite("真实胶卷归档目录")
struct RealFilmCatalogTests {
    @Test("14 款真实卷 ID 唯一，且不混入 19 款拍摄调色卷")
    func catalogIsIndependent() {
        #expect(RealFilmCatalog.all.count == 14)
        #expect(Set(RealFilmCatalog.all.map(\.id)).count == 14)
        #expect(FilmStock.importStocks.count == 14)
        #expect(FilmStock.allStocks.count == 19)
        #expect(Set(FilmStock.allStocks.map(\.id)).isDisjoint(with: Set(FilmStock.importStocks.map(\.id))))
    }

    @Test("柯达与富士均含负片和正片，正片默认 E-6")
    func negativeAndPositiveCoverage() {
        for brand in ["kodak", "fuji"] {
            let stocks = RealFilmCatalog.all.filter { $0.id.hasPrefix(brand) }
            #expect(stocks.contains { $0.kind == .negative })
            #expect(stocks.contains { $0.kind == .positive })
        }
        #expect(RealFilmCatalog.all.filter { $0.kind == .positive }.allSatisfy { $0.process == "E-6" })
    }

    @Test("QuickSnap 使用独立暗盒及 27 张规格")
    func quickSnapSpecification() {
        let spec = RealFilmCatalog.all.first { $0.id == "fuji-quicksnap-400" }
        #expect(spec?.exposures == 27)
        #expect(spec?.artwork == .fujiQuickSnap)
        #expect(spec?.stock.iso == 400)
    }

    @Test("每款真实卷都能由 FilmStock 反查同一规格")
    func stockSpecLookup() {
        for spec in RealFilmCatalog.all {
            #expect(spec.stock.realFilmSpec == spec)
        }
    }
}
