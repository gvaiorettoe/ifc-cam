//
//  NoteExportRenderer.swift
//  IFC Cam
//
//  随手记导出与卡片排版（W7 ③：长文卡片内适配+展开，导出可选长图/多页）。
//
//  - NoteTextLayout：纯测量函数（行数/块高），App 内卡片「展开/收起」与导出版式共用；
//  - NoteExportRenderer：含文字版式两种产物——
//      长图：画格照片等比 + 旁注文字块竖拼为一张长 PNG；
//      多页：一页一格（照片 + 旁注）的 A4 PDF（排版参数集中，同 TripBooklet 纪律）。
//  纯 CoreGraphics/UIKit 绘制，不进 SwiftUI；nonisolated，可单测。
//

import CoreGraphics
import Foundation
import UIKit

/// 旁注文字测量（卡片展开判定与导出版式共用的唯一口径）。
nonisolated enum NoteTextLayout {

    /// 指定宽度下的行数（向上取整；空文本 0 行）。
    static func lineCount(text: String, width: CGFloat, font: UIFont) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, width > 0 else { return 0 }
        let rect = (trimmed as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return Int(ceil(rect.height / font.lineHeight))
    }

    /// 卡片是否需要「展开/收起」（超过 maxLines 行）。
    static func needsExpansion(text: String, width: CGFloat, font: UIFont, maxLines: Int) -> Bool {
        lineCount(text: text, width: width, font: font) > maxLines
    }

    /// 导出版式里一个旁注块的高度（含上下内边距）。
    static func noteBlockHeight(text: String, width: CGFloat, font: UIFont, padding: CGFloat) -> CGFloat {
        let lines = lineCount(text: text, width: width - padding * 2, font: font)
        guard lines > 0 else { return 0 }
        return CGFloat(lines) * font.lineHeight + padding * 2
    }
}

/// 一格的版式输入（照片可空——提前封卷的留白 B 等；旁注可空）。
struct NoteLayoutItem: Sendable {
    let seq: Int
    let image: CGImage?
    let note: String?
}

enum NoteExportError: Error, Equatable {
    case noItems
    case renderFailed
}

nonisolated enum NoteExportRenderer {

    static let longImageWidth: CGFloat = 1080
    static let margin: CGFloat = 48
    static let noteFont = UIFont.systemFont(ofSize: 34)
    static let seqFont = UIFont.monospacedDigitSystemFont(ofSize: 26, weight: .medium)
    /// A4 竖版（与 TripBooklet 同）。
    static let pageSize = CGSize(width: 595.2, height: 841.8)

    // MARK: - 长图

    /// 长图总高（纯计算：随照片幅面与旁注长度单调增长）。
    static func longImageHeight(items: [NoteLayoutItem], width: CGFloat = longImageWidth) -> CGFloat {
        var height = margin
        for item in items {
            height += seqBlockHeight
            if let image = item.image {
                height += width * CGFloat(image.height) / CGFloat(max(image.width, 1)) + 16
            }
            if let note = item.note {
                height += NoteTextLayout.noteBlockHeight(text: note, width: width, font: noteFont, padding: 20) + 12
            }
            height += 16
        }
        return height + margin
    }

    private static let seqBlockHeight: CGFloat = 34

    /// 渲染长图 PNG（照片等比铺宽、旁注整块不截断）。
    static func renderLongImage(items: [NoteLayoutItem], width: CGFloat = longImageWidth) throws -> Data {
        guard !items.isEmpty else { throw NoteExportError.noItems }
        let size = CGSize(width: width, height: longImageHeight(items: items, width: width))
        // 固定 scale=1：长图像素尺寸与版式预算一致（与设备屏幕倍率无关，可断言）
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { _ in
            UIColor.systemBackground.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            var y = margin
            for item in items {
                "\(item.seq)".draw(
                    in: CGRect(x: margin, y: y, width: width - margin * 2, height: Self.seqBlockHeight),
                    withAttributes: [.font: seqFont, .foregroundColor: UIColor.secondaryLabel]
                )
                y += Self.seqBlockHeight
                if let cgImage = item.image {
                    let h = width * CGFloat(cgImage.height) / CGFloat(max(cgImage.width, 1))
                    UIImage(cgImage: cgImage).draw(in: CGRect(x: 0, y: y, width: width, height: h))
                    y += h + 16
                }
                if let note = item.note {
                    let block = NoteTextLayout.noteBlockHeight(text: note, width: width, font: noteFont, padding: 20)
                    note.draw(
                        in: CGRect(x: margin + 20, y: y + 20, width: width - margin * 2 - 40, height: block - 40),
                        withAttributes: [.font: noteFont, .foregroundColor: UIColor.label]
                    )
                    y += block + 12
                }
                y += 16
            }
        }
        guard let data = image.pngData() else { throw NoteExportError.renderFailed }
        return data
    }

    // MARK: - 多页 PDF

    /// 一页一格（照片 + 旁注）渲染到 outputURL；无内容抛 noItems。
    static func renderPDF(items: [NoteLayoutItem], to outputURL: URL) throws {
        let content = items.filter { $0.image != nil || ($0.note?.isEmpty == false) }
        guard !content.isEmpty else { throw NoteExportError.noItems }
        try? FileManager.default.removeItem(at: outputURL)
        let renderer = UIGraphicsPDFRenderer(
            bounds: CGRect(origin: .zero, size: pageSize),
            format: UIGraphicsPDFRendererFormat()
        )
        let data = renderer.pdfData { context in
            for item in content {
                context.beginPage()
                drawPDFPage(item)
            }
        }
        try data.write(to: outputURL, options: .atomic)
    }

    private static func drawPDFPage(_ item: NoteLayoutItem) {
        let width = pageSize.width - margin * 2
        var y = margin
        "\(item.seq)".draw(
            in: CGRect(x: margin, y: y, width: width, height: 30),
            withAttributes: [.font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                             .foregroundColor: UIColor.secondaryLabel]
        )
        y += 42
        if let cgImage = item.image {
            // 等比放入剩余可用幅面（不裁切）
            let maxHeight = pageSize.height * 0.55
            let scale = min(width / CGFloat(cgImage.width), maxHeight / CGFloat(cgImage.height))
            let size = CGSize(width: CGFloat(cgImage.width) * scale, height: CGFloat(cgImage.height) * scale)
            UIImage(cgImage: cgImage).draw(in: CGRect(origin: CGPoint(x: margin, y: y), size: size))
            y += size.height + 20
        }
        if let note = item.note, !note.isEmpty {
            let font = UIFont.systemFont(ofSize: 14)
            let height = NoteTextLayout.noteBlockHeight(text: note, width: width, font: font, padding: 12)
            note.draw(
                in: CGRect(x: margin + 12, y: y + 12, width: width - 24, height: height - 24),
                withAttributes: [.font: font, .foregroundColor: UIColor.label]
            )
        }
    }
}
