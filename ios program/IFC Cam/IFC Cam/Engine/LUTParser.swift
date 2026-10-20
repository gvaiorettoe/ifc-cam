//
//  LUTParser.swift
//  IFC Cam
//
//  对应 app/film_engine/color.py 的 parse_cube：只收 3D .cube，严格校验，中文错误。
//

import Foundation

/// 3D LUT，值域 [0,1]，索引约定 [b, g, r]（R 最快），与 Python parse_cube 同构。
struct LUT3D: Equatable {
    let size: Int
    /// 展平数据：data[((b * size + g) * size + r) * 3 + channel]
    let data: [Float]

    init(size: Int, data: [Float]) {
        precondition(size >= 2 && size <= 64)
        precondition(data.count == size * size * size * 3)
        self.size = size
        self.data = data
    }

    func value(b: Int, g: Int, r: Int, channel: Int) -> Float {
        data[((b * size + g) * size + r) * 3 + channel]
    }
}

enum LUTParserError: Error, Equatable {
    /// 不支持 1D/2D LUT：请提供 LUT_3D_SIZE 的三维 .cube 文件
    case unsupported1D2D
    /// 不支持非默认 DOMAIN_MIN（应为 0.0 0.0 0.0）
    case nonDefaultDomainMin
    /// 不支持非默认 DOMAIN_MAX（应为 1.0 1.0 1.0）
    case nonDefaultDomainMax
    /// LUT_3D_SIZE 声明无法解析（应为 2–64 的整数）
    case invalidSizeDeclaration
    /// LUT_3D_SIZE %d 超出支持范围 2–64
    case sizeOutOfRange(Int)
    /// 缺少 LUT_3D_SIZE 声明：这不是一个有效的 3D .cube 文件
    case missingSizeDeclaration
    /// 条目数不符：预期 %d 条，实际 %d 条
    case entryCountMismatch(expected: Int, actual: Int)
    /// LUT 含非有限数值（nan/inf）
    case nonFiniteValues
    /// LUT 数值超出 [0, 1] 范围
    case valuesOutOfRange
    /// LUT 数据行无法解析：%@
    case malformedDataLine(String)
    /// DOMAIN 声明无法解析：%@
    case malformedDomainLine(String)

    var message: String {
        switch self {
        case .unsupported1D2D:
            return "不支持 1D/2D LUT：请提供 LUT_3D_SIZE 的三维 .cube 文件"
        case .nonDefaultDomainMin:
            return "不支持非默认 DOMAIN_MIN（应为 0.0 0.0 0.0）"
        case .nonDefaultDomainMax:
            return "不支持非默认 DOMAIN_MAX（应为 1.0 1.0 1.0）"
        case .invalidSizeDeclaration:
            return "LUT_3D_SIZE 声明无法解析（应为 2–64 的整数）"
        case .sizeOutOfRange(let size):
            return "LUT_3D_SIZE \(size) 超出支持范围 2–64"
        case .missingSizeDeclaration:
            return "缺少 LUT_3D_SIZE 声明：这不是一个有效的 3D .cube 文件"
        case .entryCountMismatch(let expected, let actual):
            return "条目数不符：预期 \(expected) 条，实际 \(actual) 条"
        case .nonFiniteValues:
            return "LUT 含非有限数值（nan/inf）"
        case .valuesOutOfRange:
            return "LUT 数值超出 [0, 1] 范围"
        case .malformedDataLine(let line):
            return "LUT 数据行无法解析：\(line)"
        case .malformedDomainLine(let line):
            return "DOMAIN 声明无法解析：\(line)"
        }
    }
}

extension LUTParserError: LocalizedError {
    var errorDescription: String? { message }
}

/// nonisolated：纯文本解析，不占主 Actor。
nonisolated enum LUTParser {

    /// 解析 .cube 文本。与 Python 版逐项对应：BOM 容忍、# / TITLE 行跳过、
    /// 默认 DOMAIN 声明兼容，其余严格拒绝。
    static func parse(_ text: String) throws -> LUT3D {
        var text = text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }   // BOM 容忍

        var size: Int?
        var values: [Float] = []
        values.reserveCapacity(17 * 17 * 17 * 3)

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") { continue }
            if line.hasPrefix("LUT_1D_SIZE") || line.hasPrefix("LUT_2D_SIZE") {
                throw LUTParserError.unsupported1D2D
            }
            if line.hasPrefix("DOMAIN_MIN") || line.hasPrefix("DOMAIN_MAX") {
                let parts = line.split(separator: " ").dropFirst().prefix(3)
                var parsed: [Float] = []
                parsed.reserveCapacity(3)
                for p in parts {
                    guard let v = Float(p) else {
                        throw LUTParserError.malformedDomainLine(line)
                    }
                    parsed.append(v)
                }
                if line.hasPrefix("DOMAIN_MIN"), parsed.contains(where: { $0 != 0.0 }) {
                    throw LUTParserError.nonDefaultDomainMin
                }
                if line.hasPrefix("DOMAIN_MAX"), parsed.contains(where: { $0 != 1.0 }) {
                    throw LUTParserError.nonDefaultDomainMax
                }
                continue
            }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(separator: " ")
                guard parts.count >= 2, let declared = Int(parts[1]) else {
                    throw LUTParserError.invalidSizeDeclaration
                }
                guard (2...64).contains(declared) else {
                    throw LUTParserError.sizeOutOfRange(declared)
                }
                size = declared
                continue
            }
            let parts = line.split(separator: " ")
            if parts.count == 3 {
                var triple: [Float] = []
                triple.reserveCapacity(3)
                for p in parts {
                    guard let v = Float(p) else {
                        throw LUTParserError.malformedDataLine(line)
                    }
                    triple.append(v)
                }
                values.append(contentsOf: triple)
            }
            // 其余行（无法识别且非 3 列）与 Python 一致：忽略
        }

        guard let size else {
            throw LUTParserError.missingSizeDeclaration
        }
        let expected = size * size * size
        guard values.count / 3 == expected, values.count % 3 == 0 else {
            throw LUTParserError.entryCountMismatch(expected: expected, actual: values.count / 3)
        }
        var minValue = Float.infinity
        var maxValue = -Float.infinity
        for v in values {
            if v.isNaN || v.isInfinite { throw LUTParserError.nonFiniteValues }
            if v < minValue { minValue = v }
            if v > maxValue { maxValue = v }
        }
        if minValue < 0.0 || maxValue > 1.0 {
            throw LUTParserError.valuesOutOfRange
        }
        return LUT3D(size: size, data: values)
    }

    /// 恒等 LUT 文本（对应 Python identity_cube_text，供测试使用）。
    static func identityCubeText(size: Int = 17) -> String {
        var lines = ["LUT_3D_SIZE \(size)"]
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    lines.append(String(format: "%.6f %.6f %.6f",
                                        Float(r) / Float(size - 1),
                                        Float(g) / Float(size - 1),
                                        Float(b) / Float(size - 1)))
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
