//
//  FilmStock.swift
//  IFC Cam
//
//  胶卷型号（纯数据）。三款免费精调卷，卷名为原创品牌名，五语言均保留原文不翻译
//  （见「多语言键与文案映射.md」头部说明）。film_id 与 Web 配方保持一致，
//  调色参数（LUT/曲线/颗粒/光晕）对应本工程 Engine/ 滤镜引擎（F2 已验证对齐 Web 基准）。
//

import Foundation

struct FilmStock: Identifiable, Hashable, Sendable {
    /// 与 Web `films/*.yaml` 一致的内部 ID，配方数据迁移时保持不变。
    let id: String
    /// 原创卷名，作为品牌名在所有语言中保留原文。
    let displayName: String
    /// 风格标识（仅颗粒/风格参数，不锁真实 ISO，决策 #3）。
    let iso: Int
    /// 特性说明的本地化键（Localizable.xcstrings）。
    let descriptionKey: String
    /// 占位包装色（胶卷盒拟物素材为后续专项，此处仅用于骨架区分）。
    let hue: Double

    /// 暖色 400 —— 暖色人像方向
    static let nuanyang400 = FilmStock(
        id: "nuanyang400", displayName: "暖色 400", iso: 400,
        descriptionKey: "stock.nuanyang400.desc", hue: 0.07
    )
    /// 日光 100 —— 清淡日光方向
    static let qingri100 = FilmStock(
        id: "qingri100", displayName: "日光 100", iso: 100,
        descriptionKey: "stock.qingri100.desc", hue: 0.55
    )
    /// 黑白 400 —— 黑白纪实方向
    static let moji400 = FilmStock(
        id: "moji400", displayName: "黑白 400", iso: 400,
        descriptionKey: "stock.moji400.desc", hue: 0.0
    )

    /// 首发三款免费精调卷（决策 #7）；订阅款与自定义 LUT 后续陆续开放。
    static let freeStocks: [FilmStock] = [.nuanyang400, .qingri100, .moji400]
}
