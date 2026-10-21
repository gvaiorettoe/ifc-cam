// 正式拍摄页从内置配方装配与成片相同的基础调色配置。
import Foundation

nonisolated enum FilmPreviewConfiguration {
    private static let cache = ConfigurationCache()

    static func load(for stock: FilmStock?, bundle: Bundle = .main) throws -> Pipeline.Configuration? {
        try load(id: stock?.id, bundle: bundle)
    }

    static func load(id: String?, bundle: Bundle = .main) throws -> Pipeline.Configuration? {
        guard let id else { return nil }
        return try cache.load(id: id, bundle: bundle)
    }

    /// .cube（尤其 64³）只解析一次；相册换卷及缩略图重绘共用解析结果。
    private final class ConfigurationCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Pipeline.Configuration] = [:]

        func load(id: String, bundle: Bundle) throws -> Pipeline.Configuration {
            let key = "\(bundle.bundleURL.path)|\(id)"
            lock.lock()
            defer { lock.unlock() }
            if let value = values[key] { return value }
            let value = try Self.parse(id: id, bundle: bundle)
            values[key] = value
            return value
        }

        private static func parse(id: String, bundle: Bundle) throws -> Pipeline.Configuration {
            let profile = try Profiles.loadBundled(id: id, bundle: bundle)
            guard let lutFile = profile.lutFile else {
                throw ProfileParseError.missingField("\(id) 的 lut_file")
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
}
