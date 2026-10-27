//
//  LUTParserTests.swift
//  IFC CamTests
//
//  计划 F2 Step 1：LUT 解析——恒等 LUT → 恒等输出；坏文件/1D LUT/非默认 DOMAIN → 中文错误。
//  2026-10-21 格式矩阵 iOS 侧核对：.cube 与 Web 基准逐值对照（全数组 SHA256 + 抽点 1e-6），
//  .3dl 解析补齐并与 Python 生成向量对照（恒等/轴序互换/无头位深推断/错误用例）。
//

import CryptoKit
import Foundation
import Testing
@testable import IFC_Cam

@Suite("F2 LUT 解析")
struct LUTParserTests {

    private func assertChineseError(_ body: () throws -> LUT3D,
                                    contains substring: String,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            _ = try body()
            Issue.record("应抛出错误「\(substring)」，但实际解析成功", sourceLocation: sourceLocation)
        } catch let error as LUTParserError {
            #expect(error.message.contains(substring), "错误文案不符：\(error.message)")
            let hasCJK = error.message.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            #expect(hasCJK, "错误文案必须为中文：\(error.message)")
        } catch {
            Issue.record("抛出了非 LUTParserError 的错误：\(error)", sourceLocation: sourceLocation)
        }
    }

    @Test("恒等 LUT：解析正确，采样恒等")
    func identityLUT() throws {
        let lut = try LUTParser.parse(LUTParser.identityCubeText(size: 17))
        #expect(lut.size == 17)
        // 角点与中点采样值（索引约定 [b, g, r]，R 最快）
        #expect(lut.value(b: 0, g: 0, r: 0, channel: 0) == 0)
        #expect(lut.value(b: 16, g: 16, r: 16, channel: 2) == 1)
        #expect(abs(lut.value(b: 0, g: 0, r: 8, channel: 0) - 0.5) < 1e-7)
        #expect(abs(lut.value(b: 0, g: 8, r: 0, channel: 1) - 0.5) < 1e-7)
        #expect(abs(lut.value(b: 8, g: 0, r: 0, channel: 2) - 0.5) < 1e-7)

        // 恒等 LUT → 恒等输出（非网格点三线性插值后仍回到输入，Float32 误差 ≤ 1e-6）
        var pixels: [Float] = []
        for i in 0..<(32 * 32) {
            pixels.append(Float(i % 251) / 251.0)
            pixels.append(Float((i * 7) % 239) / 239.0)
            pixels.append(Float((i * 13) % 227) / 227.0)
        }
        let img = FloatImage(width: 32, height: 32, pixels: pixels)
        let out = Pipeline.applyLUT(img, lut: lut)
        var maxDiff = Float(0)
        for i in 0..<pixels.count {
            maxDiff = max(maxDiff, abs(out.pixels[i] - pixels[i]))
        }
        #expect(maxDiff <= 1e-6, "恒等 LUT 最大偏差 \(maxDiff)")
    }

    @Test("BOM、# 注释、TITLE、默认 DOMAIN 声明均兼容")
    func tolerantVariants() throws {
        let body = LUTParser.identityCubeText(size: 2)
        let text = "\u{FEFF}# 工具导出的注释\nTITLE \"demo\"\nDOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n" + body
        let lut = try LUTParser.parse(text)
        #expect(lut.size == 2)
        #expect(lut.data.count == 2 * 2 * 2 * 3)
    }

    @Test("1D/2D LUT → 中文错误")
    func rejects1D2D() {
        assertChineseError({ try LUTParser.parse("LUT_1D_SIZE 256\n0 0 0\n") },
                           contains: "不支持 1D/2D LUT")
        assertChineseError({ try LUTParser.parse("LUT_2D_SIZE 16\n0 0 0\n") },
                           contains: "不支持 1D/2D LUT")
    }

    @Test("非默认 DOMAIN_MIN/MAX → 中文错误")
    func rejectsNonDefaultDomain() {
        assertChineseError(
            { try LUTParser.parse("DOMAIN_MIN 0.1 0.0 0.0\n" + LUTParser.identityCubeText(size: 2)) },
            contains: "不支持非默认 DOMAIN_MIN")
        assertChineseError(
            { try LUTParser.parse("DOMAIN_MAX 1.0 1.0 2.0\n" + LUTParser.identityCubeText(size: 2)) },
            contains: "不支持非默认 DOMAIN_MAX")
    }

    @Test("尺寸声明异常：无法解析 / 超出 2–64")
    func rejectsBadSize() {
        assertChineseError({ try LUTParser.parse("LUT_3D_SIZE abc\n0 0 0\n") },
                           contains: "LUT_3D_SIZE 声明无法解析")
        assertChineseError({ try LUTParser.parse("LUT_3D_SIZE 1\n0 0 0 0 0 0\n") },
                           contains: "LUT_3D_SIZE 1 超出支持范围 2–64")
        assertChineseError({ try LUTParser.parse("LUT_3D_SIZE 65\n0 0 0\n") },
                           contains: "LUT_3D_SIZE 65 超出支持范围 2–64")
    }

    @Test("缺少尺寸声明 → 中文错误")
    func rejectsMissingSize() {
        assertChineseError({ try LUTParser.parse("0.0 0.0 0.0\n1.0 1.0 1.0\n") },
                           contains: "缺少 LUT_3D_SIZE 声明")
    }

    @Test("条目数不符 → 中文错误（含预期/实际条数）")
    func rejectsCountMismatch() {
        // LUT_3D_SIZE 2 需要 8 条，只给 7 条
        var lines = ["LUT_3D_SIZE 2"]
        for _ in 0..<7 { lines.append("0.5 0.5 0.5") }
        assertChineseError({ try LUTParser.parse(lines.joined(separator: "\n")) },
                           contains: "条目数不符：预期 8 条，实际 7 条")
    }

    @Test("非有限数值与超界数值 → 中文错误")
    func rejectsBadValues() {
        var nanLines = ["LUT_3D_SIZE 2"]
        for i in 0..<8 { nanLines.append(i == 3 ? "nan 0.5 0.5" : "0.5 0.5 0.5") }
        assertChineseError({ try LUTParser.parse(nanLines.joined(separator: "\n")) },
                           contains: "非有限数值")

        var highLines = ["LUT_3D_SIZE 2"]
        for i in 0..<8 { highLines.append(i == 5 ? "1.5 0.5 0.5" : "0.5 0.5 0.5") }
        assertChineseError({ try LUTParser.parse(highLines.joined(separator: "\n")) },
                           contains: "超出 [0, 1] 范围")

        var infLines = ["LUT_3D_SIZE 2"]
        for _ in 0..<8 { infLines.append("inf 0.5 0.5") }
        assertChineseError({ try LUTParser.parse(infLines.joined(separator: "\n")) },
                           contains: "非有限数值")
    }

    @Test("三款首发卷使用非恒等真实 LUT，解析尺寸与数值范围合法")
    func bundledLUTsParse() throws {
        for file in ["nuanyang400.cube", "qingri100.cube", "moji400.cube"] {
            let lut = try loadBundledLUT(file)
            #expect((2...64).contains(lut.size))
            #expect(lut.data.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            let maxShift = (0..<lut.data.count).map { index -> Float in
                let gridIndex = index / 3
                let r = gridIndex % lut.size
                let g = (gridIndex / lut.size) % lut.size
                let b = gridIndex / (lut.size * lut.size)
                let expected: Float
                switch index % 3 {
                case 0: expected = Float(r) / Float(lut.size - 1)
                case 1: expected = Float(g) / Float(lut.size - 1)
                default: expected = Float(b) / Float(lut.size - 1)
                }
                return abs(lut.data[index] - expected)
            }.max() ?? 0
            #expect(maxShift > 0.01, "\(file) 仍是恒等占位 LUT")
        }
    }
}

// MARK: - Web 基准对照（scripts/dump_lut_baseline.py 生成）

/// 基准 JSON 访问与逐值断言工具。
private enum LUTBaseline {
    static let dir = referenceDir.appendingPathComponent("lut")

    static func json(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: dir.appendingPathComponent(name))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func vectorText(_ relative: String) throws -> String {
        try String(contentsOf: dir.appendingPathComponent(relative), encoding: .utf8)
    }

    /// 与 Python 端 `flat.astype("<f4").tobytes()` 同序的 SHA256：
    /// 任一数值有偏差哈希即不符（逐值完整性），抽点值再按 1e-6 容差定位。
    static func sha256F32LE(_ values: [Float]) -> String {
        var bytes = [UInt8]()
        bytes.reserveCapacity(values.count * 4)
        for value in values {
            var le = value.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// 对照一个基准条目：尺寸、条目数、全数组哈希、抽点值（容差 1e-6）。
    static func assertParity(_ lut: LUT3D, entry: [String: Any], label: String) throws {
        let size = try #require(entry["size"] as? Int)
        let entries = try #require(entry["entries"] as? Int)
        let hash = try #require(entry["data_sha256_f32le"] as? String)
        #expect(lut.size == size, "\(label)：尺寸不符")
        #expect(lut.data.count == entries * 3, "\(label)：条目数不符")
        #expect(sha256F32LE(lut.data) == hash, "\(label)：全数组哈希不符（存在逐值偏差）")
        let samples = try #require(entry["samples"] as? [[String: Any]])
        var maxDiff = Float(0)
        for sample in samples {
            let b = try #require(sample["b"] as? Int)
            let g = try #require(sample["g"] as? Int)
            let r = try #require(sample["r"] as? Int)
            let expected = try #require(sample["values"] as? [Double])
            #expect(expected.count == 3)
            for channel in 0..<3 {
                let diff = abs(lut.value(b: b, g: g, r: r, channel: channel) - Float(expected[channel]))
                maxDiff = max(maxDiff, diff)
            }
        }
        #expect(maxDiff <= 1e-6, "\(label)：抽点最大偏差 \(maxDiff)")
    }
}

@Suite("格式矩阵：.cube 与 Web 基准逐值对照")
struct LUTCubeBaselineParityTests {

    @Test("Resources/Films 全部 .cube：尺寸/哈希/抽点与 Python parse_cube 一致")
    func bundledCubesMatchPythonBaseline() throws {
        let baseline = try LUTBaseline.json("cube_baseline.json")
        let files = try #require(baseline["files"] as? [String: Any])
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: bundledFilmsDir.path)
            .filter { $0.hasSuffix(".cube") }
            .sorted()
        // 基准与磁盘文件一一对应（新增/删除 .cube 时需重跑 dump 脚本）
        #expect(Set(onDisk) == Set(files.keys),
                "基准（\(files.keys.count)）与磁盘（\(onDisk.count)）文件集不符")
        for name in onDisk {
            let entry = try #require(files[name] as? [String: Any])
            let lut = try loadBundledLUT(name)
            try LUTBaseline.assertParity(lut, entry: entry, label: name)
        }
    }
}

@Suite("F2 .3dl 解析与 Web 对照")
struct LUT3DLParserTests {

    private func assertChineseError(_ body: () throws -> LUT3D,
                                    contains substring: String,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        do {
            _ = try body()
            Issue.record("应抛出错误「\(substring)」，但实际解析成功", sourceLocation: sourceLocation)
        } catch let error as LUTParserError {
            #expect(error.message.contains(substring), "错误文案不符：\(error.message)")
            let hasCJK = error.message.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            #expect(hasCJK, "错误文案必须为中文：\(error.message)")
        } catch {
            Issue.record("抛出了非 LUTParserError 的错误：\(error)", sourceLocation: sourceLocation)
        }
    }

    @Test("Python 生成的 .3dl 向量：尺寸/哈希/抽点与 parse_3dl 一致")
    func vectorsMatchPythonBaseline() throws {
        let baseline = try LUTBaseline.json("threedl_baseline.json")
        let vectors = try #require(baseline["vectors"] as? [String: Any])
        #expect(vectors.count == 6, "应含 6 个向量（恒等×4 变体、轴序互换）")
        for (name, raw) in vectors {
            let entry = try #require(raw as? [String: Any])
            let relative = try #require(entry["file"] as? String)
            let lut = try LUTParser.parse3dl(LUTBaseline.vectorText(relative))
            try LUTBaseline.assertParity(lut, entry: entry, label: name)
        }
    }

    @Test("恒等 .3dl 与恒等 .cube 同轴序同结果（量化误差 1e-3）")
    func identityMatchesCube() throws {
        let cubeLUT = try LUTParser.parse(LUTParser.identityCubeText(size: 4))
        let lut = try LUTParser.parse3dl(LUTParser.identity3dlText(size: 4))
        #expect(lut.size == 4)
        var maxDiff = Float(0)
        for i in 0..<lut.data.count {
            maxDiff = max(maxDiff, abs(lut.data[i] - cubeLUT.data[i]))
        }
        #expect(maxDiff <= 1e-3, "恒等 .3dl 与 .cube 最大偏差 \(maxDiff)")

        let pixels: [Float] = [0.2, 0.5, 0.8, 0.9, 0.1, 0.4]
        let img = FloatImage(width: 2, height: 1, pixels: pixels)
        let out3 = Pipeline.applyLUT(img, lut: lut)
        let outC = Pipeline.applyLUT(img, lut: cubeLUT)
        var applyMaxDiff = Float(0)
        for i in 0..<pixels.count {
            applyMaxDiff = max(applyMaxDiff, abs(out3.pixels[i] - outC.pixels[i]))
        }
        #expect(applyMaxDiff <= 2e-3, "applyLUT 结果最大偏差 \(applyMaxDiff)")
    }

    @Test("轴序互换：R/B 交换的 .3dl，红像素变蓝、蓝像素变红")
    func axisOrderSwapRB() throws {
        var lines = ["3DMESH", "Mesh 8 8"]
        for b in [0, 255] {
            for g in [0, 255] {
                for r in [0, 255] {
                    lines.append("\(b) \(g) \(r)")   // out = (b, g, r)：R/B 互换
                }
            }
        }
        let lut = try LUTParser.parse3dl(lines.joined(separator: "\n") + "\n")
        let img = FloatImage(width: 2, height: 1, pixels: [1, 0, 0, 0, 0, 1])   // 纯红、纯蓝
        let out = Pipeline.applyLUT(img, lut: lut)
        #expect(abs(out.pixels[0] - 0) < 1e-6 && abs(out.pixels[1] - 0) < 1e-6
                && abs(out.pixels[2] - 1) < 1e-6, "红 → 蓝：\(out.pixels[0...2])")
        #expect(abs(out.pixels[3] - 1) < 1e-6 && abs(out.pixels[4] - 0) < 1e-6
                && abs(out.pixels[5] - 0) < 1e-6, "蓝 → 红：\(out.pixels[3...5])")
    }

    @Test("无头变体按数值上限推断位深：≤255 为 8 位、>255 为 10 位")
    func headerlessBitDepthInference() throws {
        let baseline = try LUTBaseline.json("threedl_baseline.json")
        let vectors = try #require(baseline["vectors"] as? [String: Any])
        for (name, expectMid) in [("identity4_headerless_8bit", 170.0 / 255.0),
                                  ("identity4_headerless_10bit", 682.0 / 1023.0)] {
            let raw = try #require(vectors[name])
            let relative = try #require((raw as? [String: Any])?["file"] as? String)
            let lut = try LUTParser.parse3dl(LUTBaseline.vectorText(relative))
            #expect(lut.size == 4, "\(name)")
            #expect(abs(lut.value(b: 3, g: 3, r: 3, channel: 0) - 1.0) < 1e-6, "\(name)")
            #expect(abs(lut.value(b: 0, g: 0, r: 2, channel: 0) - Float(expectMid)) < 1e-6, "\(name)")
        }
    }

    @Test("iOS 恒等生成器与 Python identity_3dl_text 逐字一致")
    func identityGeneratorMatchesPython() throws {
        for (file, size, bits) in [("threedl/identity4_10bit.3dl", 4, 10),
                                   ("threedl/identity17_10bit.3dl", 17, 10),
                                   ("threedl/identity4_16bit.3dl", 4, 16)] {
            let pythonText = try LUTBaseline.vectorText(file)
            #expect(LUTParser.identity3dlText(size: size, outBits: bits) == pythonText,
                    "\(file)：生成器输出不一致")
        }
    }

    @Test("条目数非立方数（含 1D/2D 等价语义）→ 中文错误")
    func rejectsNonCubeCount() {
        assertChineseError({ try LUTParser.parse3dl("3DMESH\n0 0 0\n1 1 1\n") },
                           contains: "网格条目数 2 不是 2–64 范围内的立方数")
        // 256 条 = 1D LUT 等价语义：不是立方数，拒绝而非按 1D 解释
        let oneDEquivalent = "3DMESH\nMesh 8 8\n" + String(repeating: "0 0 0\n", count: 256)
        assertChineseError({ try LUTParser.parse3dl(oneDEquivalent) },
                           contains: "网格条目数 256 不是 2–64 范围内的立方数")
    }

    @Test("Mesh 位深异常：无法解析 / 超出 8–16 → 中文错误")
    func rejectsBadMeshBits() {
        let body = String(repeating: "0 0 0\n", count: 8)
        assertChineseError({ try LUTParser.parse3dl("Mesh x\n" + body) },
                           contains: "Mesh 位深声明无法解析")
        assertChineseError({ try LUTParser.parse3dl("Mesh 8 4\n" + body) },
                           contains: "输出位深 4 超出支持范围 8–16")
        assertChineseError({ try LUTParser.parse3dl("Mesh 8 17\n" + body) },
                           contains: "输出位深 17 超出支持范围 8–16")
    }

    @Test("负值 / 超位深上限 / 非有限数值 → 中文错误")
    func rejectsBadValues() {
        let header = "3DMESH\nMesh 8 10\n"
        assertChineseError(
            { try LUTParser.parse3dl(header + String(repeating: "-1 0 0\n", count: 8)) },
            contains: "含负数值")
        assertChineseError(
            { try LUTParser.parse3dl(header + String(repeating: "2048 0 0\n", count: 8)) },
            contains: "数值超出 1023 的位深上限")
        assertChineseError(
            { try LUTParser.parse3dl(header + "nan 0 0\n" + String(repeating: "0 0 0\n", count: 7)) },
            contains: "含非有限数值")
    }

    @Test("输入刻度行点数与网格尺寸不一致 → 中文错误；一致则忽略不影响结果")
    func scaleRowHandling() throws {
        let entries = String(repeating: "0 0 0\n", count: 8)
        assertChineseError(
            { try LUTParser.parse3dl("3DMESH\nMesh 8 10\n0 1 2 3 4\n" + entries) },
            contains: "输入刻度 5 点与网格尺寸 2 不一致")
        // 合法刻度行（2 点对应 size 2）：仅校验个数后忽略
        let lut = try LUTParser.parse3dl("3DMESH\nMesh 8 10\n0 1023\n" + entries)
        #expect(lut.size == 2)
    }

    @Test("空文件级垃圾 / 无法解析的数值行 → 中文错误")
    func rejectsGarbage() {
        assertChineseError({ try LUTParser.parse3dl("\u{FEFF}只是文本\n") },
                           contains: "缺少网格数据")
        assertChineseError(
            { try LUTParser.parse3dl("3DMESH\nMesh 8 10\n" + "a b c\n" + String(repeating: "0 0 0\n", count: 7)) },
            contains: "含无法解析的数值行")
    }
}
