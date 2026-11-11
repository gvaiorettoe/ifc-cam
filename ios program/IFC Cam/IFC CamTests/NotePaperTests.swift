//
//  NotePaperTests.swift
//  IFC CamTests
//
//  「记录一下」信纸：固定行高让任何文字（含中日韩回退字体）都落在横线上；
//  占位文字与第一行正文同一基线。真机外观另做截图走查。
//

import Testing
import UIKit
@testable import IFC_Cam

@Suite("信纸行距与横线")
@MainActor
struct NotePaperTests {

    /// 用信纸正文属性排版一段文字，返回每行的行片段与基线（TextKit 1，与 UITextView 同一排版规则）。
    private func layoutLines(_ text: String, width: CGFloat = 220) -> [(rect: CGRect, baseline: CGFloat)] {
        let storage = NSTextStorage(string: text, attributes: NotePaper.textAttributes)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        var lines: [(CGRect, CGFloat)] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
            rect, _, _, glyphRange, _ in
            let baseline = rect.minY + layout.location(forGlyphAt: glyphRange.location).y
            lines.append((rect, baseline))
        }
        return lines
    }

    @Test("中英韩混排与自动换行：每行恰好一个行距，基线落在横线上方")
    func everyLineSitsOnItsRule() {
        let text = "今天在海边拍到了灯塔和小屋，风很大\nGood morning by the sea\n안녕하세요 바다"
        let lines = layoutLines(text)
        #expect(lines.count >= 4, "需要覆盖自动换行与多语言行")
        for (index, line) in lines.enumerated() {
            #expect(abs(line.rect.height - NotePaper.linePitch) < 0.01, "第 \(index) 行行高 \(line.rect.height)")
            // 横线在本行底边；基线在横线之上、距离不超过一个字号
            let rule = NotePaper.ruleY(index: index, topInset: 0)
            #expect(line.baseline < rule && rule - line.baseline < NotePaper.fontSize,
                    "第 \(index) 行基线 \(line.baseline)，横线 \(rule)")
        }
    }

    @Test("横线等距，第一条在第一行底边")
    func rulesAreEvenlySpaced() {
        #expect(NotePaper.ruleY(index: 0) == NotePaper.textInsets.top + NotePaper.linePitch - 0.5)
        for index in 0..<10 {
            #expect(NotePaper.ruleY(index: index + 1) - NotePaper.ruleY(index: index) == NotePaper.linePitch)
        }
    }

    @Test("占位文字与第一行正文同一基线")
    func placeholderSharesFirstBaseline() throws {
        let first = try #require(layoutLines("这一刻…").first)
        let typedBaseline = NotePaper.textInsets.top + first.baseline
        let placeholderBaseline = NotePaper.placeholderTopPadding + NotePaper.font.ascender
        #expect(abs(typedBaseline - placeholderBaseline) < 1.5,
                "正文基线 \(typedBaseline)，占位基线 \(placeholderBaseline)")
    }
}
