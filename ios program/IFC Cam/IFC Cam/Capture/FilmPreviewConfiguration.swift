// 正式拍摄页从内置配方装配与成片相同的基础调色配置。
import Foundation

enum FilmPreviewConfiguration {
    static func load(for stock: FilmStock?, bundle: Bundle = .main) throws -> Pipeline.Configuration? {
        guard let stock else { return nil }
        let profile = try Profiles.loadBundled(id: stock.id, bundle: bundle)
        guard let lutFile = profile.lutFile else {
            throw ProfileParseError.missingField("\(stock.id) 的 lut_file")
        }
        let resourceName = (lutFile as NSString).deletingPathExtension
        guard let url = bundle.url(forResource: resourceName, withExtension: "cube",
                                   subdirectory: "Resources/Films")
                ?? bundle.url(forResource: resourceName, withExtension: "cube") else {
            throw ProfileParseError.missingField("资源 \(lutFile)")
        }
        let lut = try LUTParser.parse(String(contentsOf: url, encoding: .utf8))
        // F3：拍摄期硬件 EV 已作用于传感器画面，软件补偿必须为 0。
        return Pipeline.Configuration(profile: profile, lut: lut, ev: 0, seed: 0)
    }
}
