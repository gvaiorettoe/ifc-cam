//
//  LUTParserTests.swift
//  FilmProtoTests
//
//  计划 F2 Step 1：LUT 解析——恒等 LUT → 恒等输出；坏文件/1D LUT/非默认 DOMAIN → 中文错误。
//

import Foundation
import Testing
@testable import FilmProto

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

    @Test("三款首发卷的 .cube 原样解析通过（当前为恒等占位 LUT）")
    func bundledLUTsParse() throws {
        for file in ["nuanyang400.cube", "qingri100.cube", "moji400.cube"] {
            let lut = try loadBundledLUT(file)
            #expect(lut.size == 17)
            // 当前占位 LUT 为恒等：抽查网格点
            #expect(abs(lut.value(b: 4, g: 9, r: 13, channel: 0) - 13.0 / 16.0) < 1e-6)
            #expect(abs(lut.value(b: 4, g: 9, r: 13, channel: 1) - 9.0 / 16.0) < 1e-6)
            #expect(abs(lut.value(b: 4, g: 9, r: 13, channel: 2) - 4.0 / 16.0) < 1e-6)
        }
    }
}
