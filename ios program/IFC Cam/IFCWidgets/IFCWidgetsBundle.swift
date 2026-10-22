//
//  IFCWidgetsBundle.swift
//  IFCWidgets
//
//  Widget 扩展入口：胶卷余量小组件 + 冲扫进度灵动岛 Live Activity。
//

import SwiftUI
import WidgetKit

@main
struct IFCWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FilmStatusWidget()
        DevelopLiveActivityWidget()
    }
}
