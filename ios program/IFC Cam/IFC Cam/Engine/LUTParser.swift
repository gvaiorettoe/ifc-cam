//
//  LUTParser.swift
//  IFC Cam
//
//  对应 app/film_engine/color.py 的 parse_cube / parse_3dl：
//  只收 3D .cube 与 .3dl 网格，严格校验，中文错误。
//  .spi3d / Hald CLUT PNG 待自定义导入入口落地时按同契约补齐（格式矩阵 2026-10-21）。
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
    // —— .3dl（对应 Python parse_3dl）——
    /// .3dl 的 Mesh 位深声明无法解析
    case malformedMeshDeclaration
    /// .3dl 输出位深 %d 超出支持范围 8–16
    case meshBitsOutOfRange(Int)
    /// 缺少网格数据：这不是一个有效的 .3dl 文件
    case missingGridData
    /// .3dl 网格条目数 %d 不是 2–64 范围内的立方数
    case gridCountNotCube(Int)
    /// .3dl 输入刻度 %d 点与网格尺寸 %d 不一致
    case scaleLengthMismatch(scale: Int, size: Int)
    /// .3dl 含无法解析的数值行：%@…
    case malformedGridLine(String)
    /// .3dl 含非有限数值
    case nonFiniteGridValues
    /// .3dl 含负数值
    case negativeGridValues
    /// .3dl 数值超出 %d 的位深上限
    case gridValueAbovePeak(Int)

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
        case .malformedMeshDeclaration:
            return ".3dl 的 Mesh 位深声明无法解析"
        case .meshBitsOutOfRange(let bits):
            return ".3dl 输出位深 \(bits) 超出支持范围 8–16"
        case .missingGridData:
            return "缺少网格数据：这不是一个有效的 .3dl 文件"
        case .gridCountNotCube(let count):
            return ".3dl 网格条目数 \(count) 不是 2–64 范围内的立方数"
        case .scaleLengthMismatch(let scale, let size):
            return ".3dl 输入刻度 \(scale) 点与网格尺寸 \(size) 不一致"
        case .malformedGridLine(let line):
            return ".3dl 含无法解析的数值行：\(line)"
        case .nonFiniteGridValues:
            return ".3dl 含非有限数值"
        case .negativeGridValues:
            return ".3dl 含负数值"
        case .gridValueAbovePeak(let peak):
            return ".3dl 数值超出 \(peak) 的位深上限"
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

    // MARK: - .3dl（对应 Python parse_3dl / identity_3dl_text）

    /// 解析 Autodesk .3dl。与 Python 版逐项对应：BOM 容忍、# 注释跳过、
    /// 3DMESH/Mesh 头（Mesh 位深 8–16）、R 最快轴序、可选输入刻度行（仅校验个数）、
    /// 无头变体按数值上限推断 8/10 位、条目数必须为 2–64 的立方数（拒绝 1D/2D 等价语义）。
    static func parse3dl(_ text: String) throws -> LUT3D {
        var text = text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }   // BOM 容忍

        var triples: [Float] = []
        triples.reserveCapacity(17 * 17 * 17 * 3)
        var outBits: Int?
        var scaleLen = 0

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.uppercased().hasPrefix("3DMESH") { continue }
            if line.lowercased().hasPrefix("mesh ") {
                let parts = line.split(separator: " ")
                guard let last = parts.last, let bits = Int(last) else {
                    throw LUTParserError.malformedMeshDeclaration
                }
                guard (8...16).contains(bits) else {
                    throw LUTParserError.meshBitsOutOfRange(bits)
                }
                outBits = bits
                continue
            }
            let parts = line.split(separator: " ")
            if parts.count == 3 {
                var triple: [Float] = []
                triple.reserveCapacity(3)
                for p in parts {
                    guard let v = Float(p) else {
                        throw LUTParserError.malformedGridLine(String(line.prefix(24)) + "…")
                    }
                    triple.append(v)
                }
                triples.append(contentsOf: triple)
            } else if parts.count > 3, parts.allSatisfy(isIntegerToken) {
                scaleLen = parts.count   // 输入刻度行：只认个数，均匀刻度下不改变结果
            }
            // 其余行（标题/空白变体）与 Python 一致：忽略
        }

        guard !triples.isEmpty else { throw LUTParserError.missingGridData }
        let count = triples.count / 3
        let size = Int(pow(Double(count), 1.0 / 3.0).rounded())
        guard size * size * size == count, (2...64).contains(size) else {
            throw LUTParserError.gridCountNotCube(count)
        }
        if scaleLen != 0, scaleLen != size {
            throw LUTParserError.scaleLengthMismatch(scale: scaleLen, size: size)
        }
        var minValue = Float.infinity
        var maxValue = -Float.infinity
        for v in triples {
            if v.isNaN || v.isInfinite { throw LUTParserError.nonFiniteGridValues }
            if v < minValue { minValue = v }
            if v > maxValue { maxValue = v }
        }
        if minValue < 0 { throw LUTParserError.negativeGridValues }
        let peak: Float
        if let outBits {
            peak = Float((1 << outBits) - 1)
        } else {
            peak = maxValue > 255 ? 1023 : 255
        }
        if maxValue > peak {
            throw LUTParserError.gridValueAbovePeak(Int(peak))
        }
        return LUT3D(size: size, data: triples.map { $0 / peak })
    }

    /// Python str.isdigit 的 ASCII 近似：容忍前导 +/-（与 lstrip("+-") 一致）。
    private static func isIntegerToken(_ token: Substring) -> Bool {
        var rest = token
        while let first = rest.first, first == "+" || first == "-" {
            rest = rest.dropFirst()
        }
        return !rest.isEmpty && rest.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Python round() 的四舍六入五取偶（banker's rounding），供恒等生成器与 Web 逐字一致。
    private static func pyRound(_ x: Double) -> Int {
        let floor = x.rounded(.down)
        let diff = x - floor
        if diff < 0.5 { return Int(floor) }
        if diff > 0.5 { return Int(floor) + 1 }
        return Int(floor) % 2 == 0 ? Int(floor) : Int(floor) + 1
    }

    /// 恒等 .3dl 文本（对应 Python identity_3dl_text：R 最快；3DMESH + Mesh + 输入刻度行）。
    static func identity3dlText(size: Int = 17, outBits: Int = 10) -> String {
        let peak = (1 << outBits) - 1
        func quant(_ i: Int) -> Int {
            pyRound(Double(i) * Double(peak) / Double(size - 1))
        }
        var lines = ["3DMESH", "Mesh 8 \(outBits)",
                     (0..<size).map { String(quant($0)) }.joined(separator: " ")]
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    lines.append("\(quant(r)) \(quant(g)) \(quant(b))")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
