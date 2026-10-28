//
//  FilmStock.swift
//  IFC Cam
//
//  胶卷型号（纯数据）。拍摄调色卷使用原创品牌名，film_id 与 Web 配方保持一致；
//  真实导入卷独立列于 RealFilmCatalog，只记录产品/包装/归档规格，不进入调色管线。
//

import Foundation

struct FilmPaperPalette: Hashable, Sendable {
    let base: String
    let secondary: String
    let ink: String
}

struct FilmStock: Identifiable, Hashable, Sendable {
    /// 与 Web `films/*.yaml` 一致的内部 ID，配方数据迁移时保持不变。
    let id: String
    /// 原创卷名，作为品牌名在所有语言中保留原文。
    let displayName: String
    /// 风格标识（仅颗粒/风格参数，不锁真实 ISO，决策 #3）。
    let iso: Int
    /// 特性说明的本地化键（Localizable.xcstrings）。
    let descriptionKey: String
    /// 首页等既有缩略图的色相；纸标罐使用独立的 paper 三色定义。
    let hue: Double

    /// 纸标主色 / 辅色 / 油墨色；金属罐盖、卷轴与罐身始终使用中性色。
    var paper: FilmPaperPalette {
        switch id {
        case "nuanyang400":
            FilmPaperPalette(base: "#EFB845", secondary: "#EFB845", ink: "#2B2118")
        case "qingri100":
            FilmPaperPalette(base: "#EDF0E7", secondary: "#EDF0E7", ink: "#2E6B3F")
        case "moji400":
            FilmPaperPalette(base: "#181818", secondary: "#181818", ink: "#F0ECE2")
        case "qingfeng400":
            FilmPaperPalette(base: "#DDEBD8", secondary: "#5E8D72", ink: "#193C32")
        case "yinmu250":
            FilmPaperPalette(base: "#24364C", secondary: "#C6A15B", ink: "#F4EAD8")
        case "jiushiguang200":
            FilmPaperPalette(base: "#C9A97C", secondary: "#6E4734", ink: "#33251D")
        case "haian100":
            FilmPaperPalette(base: "#B9DDE0", secondary: "#377C8C", ink: "#173C46")
        case "wanxia100":
            FilmPaperPalette(base: "#E8A06F", secondary: "#814C63", ink: "#3D2330")
        case "lenglan400":
            FilmPaperPalette(base: "#7399B8", secondary: "#233E5B", ink: "#102733")
        case "fanggu400":
            FilmPaperPalette(base: "#B99A67", secondary: "#5C4835", ink: "#2B241B")
        case "qingxin200":
            FilmPaperPalette(base: "#E3EDD9", secondary: "#87A987", ink: "#254537")
        case "qiannuan200":
            FilmPaperPalette(base: "#F0DCC0", secondary: "#C59173", ink: "#503729")
        case "jietou800":
            FilmPaperPalette(base: "#39383A", secondary: "#A49B8C", ink: "#F2EDE2")
        case "manyan100":
            FilmPaperPalette(base: "#E8C6CF", secondary: "#8D6E91", ink: "#492C40")
        case "liunian400":
            FilmPaperPalette(base: "#7A523B", secondary: "#C69B68", ink: "#F6E8CE")
        case "qingshan400":
            FilmPaperPalette(base: "#3F6B58", secondary: "#9AB68D", ink: "#F4F0DF")
        case "yingyuan250":
            FilmPaperPalette(base: "#3D3156", secondary: "#B25C55", ink: "#F3E7CF")
        case "wusi500":
            FilmPaperPalette(base: "#243B4A", secondary: "#D69B52", ink: "#F2E5C4")
        case "nuanmu250":
            FilmPaperPalette(base: "#A6523F", secondary: "#E3B65D", ink: "#FCECD4")
        default:
            FilmPaperPalette(base: "#9A8F78", secondary: "#9A8F78", ink: "#241F16")
        }
    }

    var paperName: String {
        let suffix = " \(iso)"
        guard displayName.hasSuffix(suffix) else { return displayName }
        return String(displayName.dropLast(suffix.count))
    }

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

    // MARK: - 实验室卷（2026-10-21 自「0.1.0 lut」素材库接入的 16 款）
    //
    // 卷名一律原创：源文件名含真实商标/真实卷名/他人品牌，按包装红线全部重写。
    // 配方均为纯 LUT 直出（恒等曲线、无颗粒、无光晕），后续可逐卷微调。
    // 两款 65 尺寸源 LUT 已三线性重采样至 64，两款越界数值已截断至 [0,1]
    // （转换脚本 scripts/convert_lab_luts.py）。

    /// 清风 400 —— 清淡通透彩负人像
    static let qingfeng400 = FilmStock(
        id: "qingfeng400", displayName: "清风 400", iso: 400,
        descriptionKey: "stock.qingfeng400.desc", hue: 0.38
    )
    /// 银幕 250 —— 电影感冷调
    static let yinmu250 = FilmStock(
        id: "yinmu250", displayName: "银幕 250", iso: 250,
        descriptionKey: "stock.yinmu250.desc", hue: 0.60
    )
    /// 旧时光 200 —— 复古人像
    static let jiushiguang200 = FilmStock(
        id: "jiushiguang200", displayName: "旧时光 200", iso: 200,
        descriptionKey: "stock.jiushiguang200.desc", hue: 0.08
    )
    /// 海岸 100 —— 海边人像
    static let haian100 = FilmStock(
        id: "haian100", displayName: "海岸 100", iso: 100,
        descriptionKey: "stock.haian100.desc", hue: 0.52
    )
    /// 晚霞 100 —— 晚霞风光
    static let wanxia100 = FilmStock(
        id: "wanxia100", displayName: "晚霞 100", iso: 100,
        descriptionKey: "stock.wanxia100.desc", hue: 0.03
    )
    /// 冷蓝 400 —— 冷蓝电影调
    static let lenglan400 = FilmStock(
        id: "lenglan400", displayName: "冷蓝 400", iso: 400,
        descriptionKey: "stock.lenglan400.desc", hue: 0.58
    )
    /// 仿古 400 —— 做旧胶片感
    static let fanggu400 = FilmStock(
        id: "fanggu400", displayName: "仿古 400", iso: 400,
        descriptionKey: "stock.fanggu400.desc", hue: 0.10
    )
    /// 清新 200 —— 清新明亮空气感
    static let qingxin200 = FilmStock(
        id: "qingxin200", displayName: "清新 200", iso: 200,
        descriptionKey: "stock.qingxin200.desc", hue: 0.35
    )
    /// 浅暖 200 —— 浅暖日常
    static let qiannuan200 = FilmStock(
        id: "qiannuan200", displayName: "浅暖 200", iso: 200,
        descriptionKey: "stock.qiannuan200.desc", hue: 0.09
    )
    /// 街头 800 —— 硬朗街头快照
    static let jietou800 = FilmStock(
        id: "jietou800", displayName: "街头 800", iso: 800,
        descriptionKey: "stock.jietou800.desc", hue: 0.75
    )
    /// 漫颜 100 —— 动漫感肤色
    static let manyan100 = FilmStock(
        id: "manyan100", displayName: "漫颜 100", iso: 100,
        descriptionKey: "stock.manyan100.desc", hue: 0.95
    )
    /// 流年 400 —— 暖棕复古
    static let liunian400 = FilmStock(
        id: "liunian400", displayName: "流年 400", iso: 400,
        descriptionKey: "stock.liunian400.desc", hue: 0.07
    )
    /// 青杉 400 —— 青绿彩负
    static let qingshan400 = FilmStock(
        id: "qingshan400", displayName: "青杉 400", iso: 400,
        descriptionKey: "stock.qingshan400.desc", hue: 0.42
    )
    /// 影院 250 —— 影院正片感
    static let yingyuan250 = FilmStock(
        id: "yingyuan250", displayName: "影院 250", iso: 250,
        descriptionKey: "stock.yingyuan250.desc", hue: 0.68
    )
    /// 钨丝 500 —— 灯光片冷调
    static let wusi500 = FilmStock(
        id: "wusi500", displayName: "钨丝 500", iso: 500,
        descriptionKey: "stock.wusi500.desc", hue: 0.62
    )
    /// 暖幕 250 —— 电影暖调
    static let nuanmu250 = FilmStock(
        id: "nuanmu250", displayName: "暖幕 250", iso: 250,
        descriptionKey: "stock.nuanmu250.desc", hue: 0.05
    )

    /// 实验室 16 卷（当前与免费卷同列展示；订阅/分组展示为后续产品决策）。
    static let labStocks: [FilmStock] = [
        .qingfeng400, .yinmu250, .jiushiguang200, .haian100,
        .wanxia100, .lenglan400, .fanggu400, .qingxin200,
        .qiannuan200, .jietou800, .manyan100, .liunian400,
        .qingshan400, .yingyuan250, .wusi500, .nuanmu250,
    ]

    /// 全部可选拍摄调色卷：首发三款 + 实验室卷。
    static let allStocks: [FilmStock] = freeStocks + labStocks

    /// 真实胶卷归档目录；不参与拍摄调色，也不需要 LUT 或配方资源。
    static let importStocks: [FilmStock] = RealFilmCatalog.all.map(\.stock)

    var realFilmSpec: RealFilmSpec? {
        RealFilmCatalog.all.first { $0.id == id }
    }
}

enum RealFilmKind: String, Hashable, Sendable {
    case negative
    case positive
}

enum RealFilmArtworkStyle: Hashable, Sendable {
    case kodakGold, kodakColorPlus, kodakUltraMax, kodakPortra, kodakEktar, kodakEktachrome
    case fujiC200, fujiSuperia, fujiPro400H, fujiVelvia, fujiProvia, fujiQuickSnap
}

struct RealFilmSpec: Identifiable, Hashable, Sendable {
    let stock: FilmStock
    let kind: RealFilmKind
    let process: String
    let exposures: Int
    let artwork: RealFilmArtworkStyle

    var id: String { stock.id }
}

enum RealFilmCatalog {
    static let all: [RealFilmSpec] = [
        spec("kodak-gold-200", "Kodak Gold 200", 200, .negative, "C-41", 36, .kodakGold, 0.11),
        spec("kodak-colorplus-200", "Kodak ColorPlus 200", 200, .negative, "C-41", 36, .kodakColorPlus, 0.10),
        spec("kodak-ultramax-400", "Kodak UltraMax 400", 400, .negative, "C-41", 36, .kodakUltraMax, 0.59),
        spec("kodak-portra-160", "Kodak Portra 160", 160, .negative, "C-41", 36, .kodakPortra, 0.05),
        spec("kodak-portra-400", "Kodak Portra 400", 400, .negative, "C-41", 36, .kodakPortra, 0.04),
        spec("kodak-portra-800", "Kodak Portra 800", 800, .negative, "C-41", 36, .kodakPortra, 0.02),
        spec("kodak-ektar-100", "Kodak Ektar 100", 100, .negative, "C-41", 36, .kodakEktar, 0.98),
        spec("kodak-ektachrome-e100", "Kodak Ektachrome E100", 100, .positive, "E-6", 36, .kodakEktachrome, 0.12),
        spec("fuji-c200", "Fujicolor C200", 200, .negative, "C-41", 36, .fujiC200, 0.36),
        spec("fuji-superia-xtra-400", "Fujicolor Superia X-TRA 400", 400, .negative, "C-41", 36, .fujiSuperia, 0.37),
        spec("fuji-pro-400h", "Fujifilm Pro 400H", 400, .negative, "C-41", 36, .fujiPro400H, 0.43),
        spec("fuji-velvia-50", "Fujichrome Velvia 50", 50, .positive, "E-6", 36, .fujiVelvia, 0.83),
        spec("fuji-provia-100f", "Fujichrome Provia 100F", 100, .positive, "E-6", 36, .fujiProvia, 0.67),
        spec("fuji-quicksnap-400", "Fujifilm QuickSnap Flash 400", 400, .negative, "C-41", 27, .fujiQuickSnap, 0.34),
    ]

    private static func spec(
        _ id: String, _ name: String, _ iso: Int, _ kind: RealFilmKind,
        _ process: String, _ exposures: Int, _ artwork: RealFilmArtworkStyle, _ hue: Double
    ) -> RealFilmSpec {
        RealFilmSpec(
            stock: FilmStock(id: id, displayName: name, iso: iso, descriptionKey: "", hue: hue),
            kind: kind, process: process, exposures: exposures, artwork: artwork
        )
    }
}
