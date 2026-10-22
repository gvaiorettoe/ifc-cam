//
//  NoteLayoutTests.swift
//  IFC CamTests
//
//  W7 ③ 随手记长文版式（引擎级纯函数/产物验证，视觉待真机）：
//  ① 行数测量：空 0 行、短文 1 行、长文超行数阈值——卡片展开/收起判定据此
//  ② 长图：PNG 可解码、高度 = 纯函数预算值、旁注更长则图更高（不裁字）
//  ③ 多页 PDF：一格一页、页数等于内容格数、空内容抛 noItems
//

import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import IFC_Cam

@Suite("旁注版式：长文适配与导出")
struct NoteLayoutTests {

    private let font = UIFont.systemFont(ofSize: 34)

    /// 合成 CGImage（4×3 纯色）。
    private func makeImage() throws -> CGImage {
        var rgba = [UInt8](repeating: 255, count: 4 * 3 * 4)
        for p in 0..<12 {
            rgba[p * 4] = 90; rgba[p * 4 + 1] = 120; rgba[p * 4 + 2] = 160
        }
        enum E: Error { case failed }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(
                width: 4, height: 3, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw E.failed }
        return image
    }

    // MARK: - ① 测量

    @Test("行数测量：空 0、短文 1、长文超阈值；needsExpansion 与 maxLines 一致")
    func lineMeasurement() {
        let width: CGFloat = 120
        let small = UIFont.systemFont(ofSize: 11)
        #expect(NoteTextLayout.lineCount(text: "", width: width, font: small) == 0)
        #expect(NoteTextLayout.lineCount(text: "海边", width: width, font: small) == 1)

        let long = String(repeating: "海边长文：保留原始比例，不裁切、不拉伸。", count: 30)
        #expect(NoteTextLayout.needsExpansion(text: long, width: width, font: small, maxLines: 2))
        #expect(!NoteTextLayout.needsExpansion(text: "海边", width: width, font: small, maxLines: 2))
        // 导出字号下块高随文字单调增长
        let shortHeight = NoteTextLayout.noteBlockHeight(text: "海边", width: 1080, font: font, padding: 20)
        let longHeight = NoteTextLayout.noteBlockHeight(text: long, width: 1080, font: font, padding: 20)
        #expect(longHeight > shortHeight)
        #expect(NoteTextLayout.noteBlockHeight(text: "", width: 1080, font: font, padding: 20) == 0)
    }

    // MARK: - ② 长图

    @Test("长图：PNG 可解码，高度 = 预算值；旁注更长则更高")
    func longImage() throws {
        let image = try makeImage()
        let short = [NoteLayoutItem(seq: 1, image: image, note: "海边")]
        let long = [NoteLayoutItem(seq: 1, image: image,
                                   note: String(repeating: "长文旁注。", count: 200))]

        let shortData = try NoteExportRenderer.renderLongImage(items: short)
        let longData = try NoteExportRenderer.renderLongImage(items: long)

        let shortPNG = try #require(UIImage(data: shortData))
        let longPNG = try #require(UIImage(data: longData))
        // 位图高度为整数像素：预算值取整后 ±1 容差
        #expect(abs(shortPNG.size.height - NoteExportRenderer.longImageHeight(items: short)) <= 1)
        #expect(longPNG.size.height > shortPNG.size.height)
        #expect(abs(longPNG.size.height - NoteExportRenderer.longImageHeight(items: long)) <= 1)
        // 宽度恒定
        #expect(shortPNG.size.width == NoteExportRenderer.longImageWidth)
    }

    // MARK: - ③ 多页 PDF

    @Test("多页 PDF：一格一页；空内容抛 noItems")
    func multiPagePDF() throws {
        let image = try makeImage()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("note-layout-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        let items = [
            NoteLayoutItem(seq: 1, image: image, note: "第一格"),
            NoteLayoutItem(seq: 2, image: nil, note: String(repeating: "只有文字的长格。", count: 100)),
            NoteLayoutItem(seq: 3, image: image, note: nil),
        ]
        try NoteExportRenderer.renderPDF(items: items, to: url)

        let document = try #require(CGPDFDocument(url as CFURL))
        #expect(document.numberOfPages == 3)

        #expect(throws: NoteExportError.noItems) {
            try NoteExportRenderer.renderPDF(
                items: [NoteLayoutItem(seq: 1, image: nil, note: nil)], to: url)
        }
    }
}
