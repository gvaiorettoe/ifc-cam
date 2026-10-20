//
//  AppLanguage.swift
//  IFC Cam
//
//  应用内语言模型与解析。跟随系统（默认）+ 五种语言手动切换（决策 #26）。
//  回退语义对齐 Web `app/static/js/i18n.js` 的 currentLang：
//  zh-HK/zh-TW/zh-Hant → 繁中；zh-* → 简中；ja/ko 各自；其余回退英文。
//  原生侧不搬用 JS 语言表，仅复用其语言判定语义；文案经 String Catalog 提供。
//

import Foundation

/// 支持的手动语言选项。rawValue 即 String Catalog 的语言标识。
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en
    case ja
    case ko

    var id: String { rawValue }

    /// 各语言自名称（语言列表中始终以自身语言显示，不随当前语言翻译）。
    var displayName: String {
        switch self {
        case .zhHans: "简体中文"
        case .zhHant: "繁體中文"
        case .en: "English"
        case .ja: "日本語"
        case .ko: "한국어"
        }
    }
}

enum LanguageResolver {
    /// 解析最终生效语言。`manual` 为设置页持久化的选择（"system" 或 AppLanguage.rawValue）。
    static func resolve(
        manual: String?,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        if let manual, manual != "system", let language = AppLanguage(rawValue: manual) {
            return language
        }
        return resolveSystem(preferredLanguages: preferredLanguages)
    }

    /// 跟随系统时的映射，逐条对齐 Web currentLang：
    /// 繁中（tw/hk/hant）→ 简中 → 日 → 韩 → 回退英文。
    static func resolveSystem(preferredLanguages: [String]) -> AppLanguage {
        let nav = (preferredLanguages.first ?? "en").lowercased()
        if nav.contains("tw") || nav.contains("hk") || nav.contains("hant") {
            return .zhHant
        }
        if nav.hasPrefix("zh") { return .zhHans }
        if nav.hasPrefix("ja") { return .ja }
        if nav.hasPrefix("ko") { return .ko }
        return .en
    }
}
