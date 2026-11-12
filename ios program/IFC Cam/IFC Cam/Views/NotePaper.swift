//
//  NotePaper.swift
//  IFC Cam
//
//  「记录一下」的信纸与卡片（2026-11-11 用户反馈：详情页浮框太丑，文字底色太丑）：
//  - NotePaper：纸色 / 横线 / 墨色与固定行距，编辑器和只读卡片共用一套口径；
//  - RuledNoteTextView：UIKit 文本视图，每行固定 30pt，横线画在每行底边并随文字滚动。
//    SwiftUI TextEditor 的行距按字体自然行高累加（约 33pt），中日韩字形的回退字体更高，
//    文字会逐行漂离固定间距的横线；固定行高让任何文字都落在线上；
//  - SprocketBand：底片齿孔带（原在 TwinNoteView，半格同格页与照片详情卡片共用）；
//  - NoteCardView：有旁注的照片在详情页按同格页的版式呈现——齿孔带 + 照片 + 信纸，
//    竖屏上图下文、界面横屏左右排列，照片 : 文字 = 1 : 1
//    （设计 §3.1 / 决策 #32：App 内为「带固定文字版面的卡片」，不再浮框压在照片上）。
//

import SwiftUI
import UIKit

/// 信纸视觉与排版口径。纸张是实体物件（同胶卷罐纸标），明暗主题都保持纸色，深色下略压暗防刺眼。
enum NotePaper {
    static var fontSize: CGFloat { UIFontMetrics(forTextStyle: .body).scaledValue(for: 16) }
    /// 每行固定 30pt（Web 信纸 16px 字 / 30px 行距），横线间距与之一致。
    static var linePitch: CGFloat { UIFontMetrics(forTextStyle: .body).scaledValue(for: 30) }
    /// 文字区内边距（横线从上边距起算，第一条线在第一行底边）。
    static let textInsets = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)

    static let paperLight = UIColor(red: 0xF6 / 255, green: 0xF0 / 255, blue: 0xE2 / 255, alpha: 1)
    static let paperDark = UIColor(red: 0xDD / 255, green: 0xD4 / 255, blue: 0xC1 / 255, alpha: 1)
    static let ruleLight = UIColor(red: 0xD6 / 255, green: 0xC7 / 255, blue: 0xA9 / 255, alpha: 1)
    static let ruleDark = UIColor(red: 0xBE / 255, green: 0xAE / 255, blue: 0x8F / 255, alpha: 1)
    static let inkColor = UIColor(red: 0x3A / 255, green: 0x31 / 255, blue: 0x29 / 255, alpha: 1)

    /// 纸色（随系统明暗切换的动态色，SwiftUI 与 UIKit 共用）。
    static let uiPaper = UIColor { $0.userInterfaceStyle == .dark ? paperDark : paperLight }
    static let uiRule = UIColor { $0.userInterfaceStyle == .dark ? ruleDark : ruleLight }

    static var paper: Color { Color(uiColor: uiPaper) }
    static var ink: Color { Color(uiColor: inkColor) }
    static var placeholder: Color { Color(uiColor: inkColor).opacity(0.42) }
    /// 纸上小按钮（emoji / 语音）的底色。
    static var chip: Color { Color(uiColor: inkColor).opacity(0.07) }

    static var font: UIFont { .systemFont(ofSize: fontSize) }

    /// 固定行高的正文属性：每行恰好 linePitch，与横线一一对应（与所用字体无关）。
    static var textAttributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = linePitch
        style.maximumLineHeight = linePitch
        return [.font: font, .paragraphStyle: style, .foregroundColor: inkColor]
    }

    /// 第 n 条横线（从 0 起）在文字区内的 y：固定行高下第 n 行的底边。
    static func ruleY(index: Int, topInset: CGFloat = textInsets.top) -> CGFloat {
        topInset + CGFloat(index + 1) * linePitch - 0.5
    }

    /// SwiftUI 占位文字的上边距，使其基线与固定行高下第一行文字的基线重合
    /// （固定行高的多余空间加在字形上方，基线 = 行底 − 下伸部）。
    static var placeholderTopPadding: CGFloat {
        textInsets.top + linePitch + font.descender - font.ascender
    }
}

// MARK: - 横线文本视图

/// 信纸文本：可编辑（记录一下）或只读（详情卡片）。横线是文本视图的子视图，随内容滚动。
struct RuledNoteTextView: UIViewRepresentable {
    @Binding var text: String
    var isEditable = true
    /// 只读卡片点按（进入编辑）；可编辑时不用。
    var onTap: (() -> Void)?
    /// 直接设在 UIKit 文本视图上（UI 测试定位编辑器）。
    var accessibilityID: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onTap: onTap)
    }

    func makeUIView(context: Context) -> RuledTextView {
        let view = RuledTextView()
        view.backgroundColor = .clear
        view.textContainerInset = NotePaper.textInsets
        view.textContainer.lineFragmentPadding = 0
        view.typingAttributes = NotePaper.textAttributes
        view.tintColor = NotePaper.inkColor
        view.isEditable = isEditable
        view.isSelectable = isEditable
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityIdentifier = accessibilityID
        view.delegate = context.coordinator
        view.setNoteText(text)
        if !isEditable {
            let tap = UITapGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.handleTap))
            view.addGestureRecognizer(tap)
        }
        return view
    }

    func updateUIView(_ view: RuledTextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onTap = onTap
        if view.text != text {
            view.setNoteText(text)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var onTap: (() -> Void)?

        init(text: Binding<String>, onTap: (() -> Void)?) {
            self.text = text
            self.onTap = onTap
        }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }

        @objc func handleTap() {
            onTap?()
        }
    }
}

/// 横线随内容滚动：画在 UIScrollView 的子视图里，位于文字之下。
final class RuledTextView: UITextView {
    private let rules = RuleLinesView()

    init() {
        super.init(frame: .zero, textContainer: nil)
        rules.isUserInteractionEnabled = false
        rules.backgroundColor = .clear
        rules.isOpaque = false
        insertSubview(rules, at: 0)
        // 明暗切换时重画横线（纸色为动态色）
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RuledTextView, _) in
            view.rules.setNeedsDisplay()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: RuledTextView, _) in
            let selected = view.selectedRange
            view.setNoteText(view.text)
            view.selectedRange = selected
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// 程序写入（初值 / 语音识别并入）：保持固定行高属性，光标落到末尾。
    func setNoteText(_ value: String) {
        attributedText = NSAttributedString(string: value, attributes: NotePaper.textAttributes)
        typingAttributes = NotePaper.textAttributes
        rules.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = max(contentSize.height, bounds.height) + NotePaper.linePitch
        let frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        if rules.frame != frame {
            rules.frame = frame
            rules.topInset = textContainerInset.top
            rules.setNeedsDisplay()
        }
        sendSubviewToBack(rules)
    }
}

/// 信纸横线：每行底边一条 1pt 细线。
private final class RuleLinesView: UIView {
    var topInset: CGFloat = NotePaper.textInsets.top

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setStrokeColor(NotePaper.uiRule.resolvedColor(with: traitCollection).cgColor)
        context.setLineWidth(1)
        var index = 0
        var y = NotePaper.ruleY(index: index, topInset: topInset)
        while y < bounds.height {
            if y >= rect.minY - 1, y <= rect.maxY + 1 {
                context.move(to: CGPoint(x: 0, y: y))
                context.addLine(to: CGPoint(x: bounds.width, y: y))
            }
            index += 1
            y = NotePaper.ruleY(index: index, topInset: topInset)
        }
        context.strokePath()
    }
}

// MARK: - 齿孔带

/// 齿孔带（概念稿 05/07：黑色片基、白色齿孔）：竖屏横带（上下边）/ 横屏竖带（左右边）。
struct SprocketBand: View {
    let vertical: Bool

    var body: some View {
        Canvas { context, size in
            let period: CGFloat = 22
            let hole: CGFloat = 8
            if vertical {
                var y: CGFloat = 7
                while y + hole <= size.height - 4 {
                    let rect = CGRect(x: (size.width - hole) / 2, y: y, width: hole, height: hole)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(.white))
                    y += period
                }
            } else {
                var x: CGFloat = 7
                while x + hole <= size.width - 4 {
                    let rect = CGRect(x: x, y: (size.height - hole) / 2, width: hole, height: hole)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(.white))
                    x += period
                }
            }
        }
        .frame(width: vertical ? 14 : nil, height: vertical ? nil : 14)
        .frame(maxWidth: vertical ? 14 : .infinity, maxHeight: vertical ? .infinity : 14)
        .background(Color.black)
        .accessibilityHidden(true)
    }
}

// MARK: - 详情页卡片

/// 有旁注的照片在详情页的呈现：与半格同格页「记录一下」同一版式，照片仍可双指放大、长按看实况；
/// 点按信纸进入编辑。
struct NoteCardView: View {
    let record: PhotoRecord
    let note: String
    let isCurrent: Bool
    @Binding var pagingLocked: Bool
    let onEdit: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let sideBySide = TwinLayout.usesSideBySide(containerSize: proxy.size)
            Group {
                if sideBySide {
                    HStack(spacing: 0) {
                        SprocketBand(vertical: true)
                        photo
                        paper
                        SprocketBand(vertical: true)
                    }
                } else {
                    VStack(spacing: 0) {
                        SprocketBand(vertical: false)
                        photo
                        paper
                        SprocketBand(vertical: false)
                    }
                }
            }
            .background(.thinMaterial)
        }
    }

    private var photo: some View {
        NormalPhotoZoomView(record: record, isCurrent: isCurrent,
                            pagingLocked: $pagingLocked, frostedMargins: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var paper: some View {
        RuledNoteTextView(text: .constant(note), isEditable: false, onTap: onEdit)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NotePaper.paper)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("twin.recordNote"))
            .accessibilityValue(Text(verbatim: note))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onEdit() }
            .accessibilityIdentifier("detail.noteCard")
    }
}
