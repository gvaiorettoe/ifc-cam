//
//  TopBarButtons.swift
//  IFC Cam
//
//  顶栏圆形按键统一口径（2026-11-12 用户真机反馈：各页右上角按键大小、比例不一）。
//  基准是胶卷册右上角的系统工具栏图标键：iOS 26 起由系统画 44pt 玻璃圆。
//  - 工具栏里的图标键：只给 Label + iconOnly，不自绘底，也不给图标加 44pt 外框——
//    外框会被系统再包一圈内边距，圆就变成椭圆（回忆页「+」即此问题）。
//  - 同一位置有多个图标键时，用 ToolbarSpacer(.fixed) 隔开，各自成圆，不并成一条胶囊。
//    来源：Apple Landmarks 示例
//    https://developer.apple.com/documentation/swiftui/landmarks-refining-the-system-provided-glass-effect-in-toolbars
//  - 工具栏确认位一律用对勾图标（ConfirmToolbarLabel）：「好了」以及「导入并封卷」「发送验证码」
//    「开始同步」「兑换」等动作键都一样（2026-11-12 用户确认）；旁白仍读各自原文字。
//    「取消」「选择」等文字键维持系统胶囊。
//  - 没有导航栏的全屏页（幻灯片、卷内看图）用 topBarCircleBackground() 画同尺寸、同材质的圆。
//    来源：https://github.com/conorluddy/LiquidGlassReference
//

import SwiftUI

/// 工具栏确认键的标签：对勾图标。title 只给 VoiceOver 与 UI 测试读，默认「好了 / Done」；
/// 具体动作传自己的文案键（如 "import.seal"），旁白就读「导入并封卷」。
struct ConfirmToolbarLabel: View {
    var title: LocalizedStringKey = "common.done"

    var body: some View {
        Label(title, systemImage: "checkmark")
            .labelStyle(.iconOnly)
    }
}

/// 工具栏里两个图标键之间的固定间隔：iOS 26 起把相邻图标键拆成各自的玻璃圆；更早的系统不需要。
struct TopBarCircleSpacer: ToolbarContent {
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
    }
}

extension View {
    /// 无导航栏页面的顶栏圆形键：与系统导航栏图标键同为 44pt 圆。
    /// 图标按工具栏口径取 17pt + large 符号比例（iPhone 18 Pro 模拟器实测：「+」宽 18pt、
    /// 返回箭头高约 18.7pt，与系统键逐像素对齐）。
    /// iOS 26+ 用 Liquid Glass（interactive 提供按压反馈），更早的系统退回 ultraThinMaterial。
    @ViewBuilder
    func topBarCircleBackground() -> some View {
        let label = font(.system(size: 17, weight: .medium))
            .imageScale(.large)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        if #available(iOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: .circle)
        } else {
            label.background(.ultraThinMaterial, in: Circle())
        }
    }
}
