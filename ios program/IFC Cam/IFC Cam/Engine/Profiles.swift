//
//  Profiles.swift
//  IFC Cam
//
//  对应 app/film_engine/profiles.py：FilmProfile 与扁平 YAML 的最小解析（不引入第三方依赖）。
//  三款首发卷（nuanyang400 / qingri100 / moji400）的 YAML 原样拷贝自 data/films/。
//

import Foundation

/// 胶卷配方，字段与 Python FilmProfile 一一对应。
struct FilmProfile: Equatable {
    var id: String
    var name: String
    var iso: Int
    var kind: String            // "builtin" | "custom"
    var lutFile: String?
    var evBias: Float
    var curve: [SIMD2<Float>]   // [[x, y], ...]，x 单调递增
    var grainStrength: Float
    var grainSize: Int
    var halationEnabled: Bool
    var halationStrength: Float
    var halationRadius: Float
    var halationTint: SIMD3<Float>
    var description: String
}

enum ProfileParseError: Error, Equatable {
    /// YAML 行无法解析：%@
    case malformedLine(String)
    /// 配方文件缺少必需字段：%@
    case missingField(String)
    /// 字段 %@ 的数值无法解析：%@
    case invalidNumber(field: String, value: String)
    /// 字段 %@ 的列表无法解析：%@
    case invalidList(field: String, value: String)

    var message: String {
        switch self {
        case .malformedLine(let line):
            return "YAML 行无法解析：\(line)"
        case .missingField(let field):
            return "配方文件缺少必需字段：\(field)"
        case .invalidNumber(let field, let value):
            return "字段 \(field) 的数值无法解析：\(value)"
        case .invalidList(let field, let value):
            return "字段 \(field) 的列表无法解析：\(value)"
        }
    }
}

extension ProfileParseError: LocalizedError {
    var errorDescription: String? { message }
}

/// nonisolated：纯文本解析，不占主 Actor。
nonisolated enum Profiles {

    /// 从 YAML 文本解析配方（对应 Python load_profile）。
    /// 只支持首发三款用到的扁平 schema：key: 标量 / key: [a, b, c] / key: [[x, y], ...]。
    static func load(yaml text: String) throws -> FilmProfile {
        var scalars: [String: String] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else {
                throw ProfileParseError.malformedLine(line)
            }
            let key = String(line[line.startIndex..<colon])
                .trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            // 行尾注释（" #" 起）仅对标量生效；列表内不含 #
            if !value.hasPrefix("["), let hashRange = value.range(of: " #") {
                value = String(value[value.startIndex..<hashRange.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }
            scalars[key] = value
        }

        func required(_ key: String) throws -> String {
            guard let v = scalars[key], !v.isEmpty else {
                throw ProfileParseError.missingField(key)
            }
            return v
        }
        func optionalFloat(_ key: String, default d: Float) throws -> Float {
            guard let raw = scalars[key], !raw.isEmpty else { return d }
            guard let v = Float(raw) else {
                throw ProfileParseError.invalidNumber(field: key, value: raw)
            }
            return v
        }
        func optionalInt(_ key: String, default d: Int) throws -> Int {
            guard let raw = scalars[key], !raw.isEmpty else { return d }
            guard let v = Int(raw) else {
                throw ProfileParseError.invalidNumber(field: key, value: raw)
            }
            return v
        }

        let id = try required("id")
        let name = try required("name")
        let isoRaw = try required("iso")
        guard let iso = Int(isoRaw) else {
            throw ProfileParseError.invalidNumber(field: "iso", value: isoRaw)
        }

        let kind = scalars["kind"].flatMap { $0.isEmpty ? nil : $0 } ?? "builtin"
        let lutFile = scalars["lut_file"].flatMap { ($0.isEmpty || $0 == "null") ? nil : $0 }

        let curve: [SIMD2<Float>]
        if let raw = scalars["curve"], !raw.isEmpty {
            curve = try parsePointList(raw, field: "curve")
        } else {
            curve = [SIMD2(0, 0), SIMD2(1, 1)]
        }

        let tintRaw = scalars["halation_tint"].flatMap { $0.isEmpty ? nil : $0 }
        let tint: SIMD3<Float>
        if let tintRaw {
            let components = try parseFloatList(tintRaw, field: "halation_tint")
            guard components.count == 3 else {
                throw ProfileParseError.invalidList(field: "halation_tint", value: tintRaw)
            }
            tint = SIMD3(components[0], components[1], components[2])
        } else {
            tint = SIMD3(1.0, 0.4, 0.25)
        }

        return FilmProfile(
            id: id,
            name: name,
            iso: iso,
            kind: kind,
            lutFile: lutFile,
            evBias: try optionalFloat("ev_bias", default: 0.0),
            curve: curve,
            grainStrength: try optionalFloat("grain_strength", default: 0.0),
            grainSize: try optionalInt("grain_size", default: 1),
            halationEnabled: (scalars["halation_enabled"] ?? "false") == "true",
            halationStrength: try optionalFloat("halation_strength", default: 0.0),
            halationRadius: try optionalFloat("halation_radius", default: 0.0),
            halationTint: tint,
            description: scalars["description"] ?? ""
        )
    }

    /// 从工程资源加载三款首发配方之一。
    static func loadBundled(id: String, bundle: Bundle = .main) throws -> FilmProfile {
        guard let url = bundle.url(forResource: id, withExtension: "yaml", subdirectory: "Resources/Films")
                ?? bundle.url(forResource: id, withExtension: "yaml") else {
            throw ProfileParseError.missingField("资源 \(id).yaml")
        }
        return try load(yaml: String(contentsOf: url, encoding: .utf8))
    }

    // MARK: - 最小 YAML 列表解析

    /// "[1.0, 0.4, 0.25]" → [Float]
    private static func parseFloatList(_ raw: String, field: String) throws -> [Float] {
        guard raw.hasPrefix("["), raw.hasSuffix("]") else {
            throw ProfileParseError.invalidList(field: field, value: raw)
        }
        let inner = raw.dropFirst().dropLast()
        if inner.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        return try inner.split(separator: ",").map { part in
            let token = part.trimmingCharacters(in: .whitespaces)
            guard let v = Float(token) else {
                throw ProfileParseError.invalidNumber(field: field, value: token)
            }
            return v
        }
    }

    /// "[[0.0, 0.0], [0.25, 0.23], ...]" → [SIMD2<Float>]
    private static func parsePointList(_ raw: String, field: String) throws -> [SIMD2<Float>] {
        guard raw.hasPrefix("["), raw.hasSuffix("]") else {
            throw ProfileParseError.invalidList(field: field, value: raw)
        }
        var points: [SIMD2<Float>] = []
        var depth = 0
        var current = ""
        var pairs: [String] = []
        for ch in raw.dropFirst().dropLast() {
            switch ch {
            case "[":
                depth += 1
                if depth > 1 { current.append(ch) }
            case "]":
                depth -= 1
                if depth == 0 {
                    pairs.append(current)
                    current = ""
                } else if depth > 0 {
                    current.append(ch)
                }
            default:
                if depth >= 1 { current.append(ch) }
            }
        }
        guard depth == 0, !pairs.isEmpty else {
            throw ProfileParseError.invalidList(field: field, value: raw)
        }
        for pair in pairs {
            let numbers = try pair.split(separator: ",").map { token -> Float in
                let t = token.trimmingCharacters(in: .whitespaces)
                guard let v = Float(t) else {
                    throw ProfileParseError.invalidNumber(field: field, value: t)
                }
                return v
            }
            guard numbers.count == 2 else {
                throw ProfileParseError.invalidList(field: field, value: raw)
            }
            points.append(SIMD2(numbers[0], numbers[1]))
        }
        return points
    }
}
