//
//  AppSettings.swift
//  IFC Cam
//
//  应用设置（UserDefaults 持久化）。语言手动选择经 `.environment(\.locale, …)`
//  注入生效，刷新/重启后保留。奶油胶片/暗房的专属调色板为后续专项，
//  骨架阶段主题仅映射明/暗外观，控件保持系统默认与语义色。
//

import SwiftUI

/// 主题（决策 #9）：奶油胶片=浅色、午夜暗房=深色、跟随系统默认。
enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system
    case cream
    case darkroom

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .cream: .light
        case .darkroom: .dark
        }
    }
}

/// 强调色（决策 #9 用户可自定义）。default 使用系统默认 tint。
enum AppAccent: String, CaseIterable, Identifiable, Sendable {
    case `default`
    case mistBlue
    case pineGreen
    case mutedPlum
    case clayRed
    case slate

    var id: String { rawValue }

    var color: Color? {
        switch self {
        case .default: nil
        case .mistBlue: Color(red: 0.42, green: 0.60, blue: 0.74)
        case .pineGreen: Color(red: 0.30, green: 0.55, blue: 0.42)
        case .mutedPlum: Color(red: 0.55, green: 0.45, blue: 0.62)
        case .clayRed: Color(red: 0.72, green: 0.42, blue: 0.35)
        case .slate: Color(red: 0.42, green: 0.45, blue: 0.50)
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    enum Key {
        static let language = "settings.language"
        static let theme = "settings.theme"
        static let accent = "settings.accent"
        static let freeAdvance = "settings.freeAdvance"
        static let recordLocation = "settings.recordLocation"
        static let saveToSystem = "settings.saveToSystem"
        static let sounds = "settings.sounds"
        static let haptics = "settings.haptics"
        static let reduceMotion = "settings.reduceMotion"
        /// 普通模式偏好（对齐 Web localStorage：normal.film / normal.live / normal.halfMode）。
        static let normalFilmSimID = "normal.filmSimID"
        static let normalLiveOn = "normal.liveOn"
        static let normalHalfMode = "normal.halfMode"
    }

    private let defaults: UserDefaults

    /// "system" 或 AppLanguage.rawValue。
    var languagePref: String {
        didSet { defaults.set(languagePref, forKey: Key.language) }
    }
    var themeRaw: String {
        didSet { defaults.set(themeRaw, forKey: Key.theme) }
    }
    var accentRaw: String {
        didSet { defaults.set(accentRaw, forKey: Key.accent) }
    }
    /// 免过片模式：拍完自动过片，快门不锁定（默认关闭，保留扳手仪式）。
    var freeAdvance: Bool {
        didSet { defaults.set(freeAdvance, forKey: Key.freeAdvance) }
    }
    /// 记录拍摄地点（默认开；权限按场景申请，§5.7）。待接入 Core Location。
    var recordLocation: Bool {
        didSet { defaults.set(recordLocation, forKey: Key.recordLocation) }
    }
    /// 拍摄后同时写入系统相册（决策 #21）。待接入 PhotoKit。
    var saveToSystem: Bool {
        didSet { defaults.set(saveToSystem, forKey: Key.saveToSystem) }
    }
    /// §5.4：拟音 / 震动 / 减少动画开关；震动用于拍摄、变焦、镜头切换、过片、选片与胶卷架落点。
    var sounds: Bool {
        didSet { defaults.set(sounds, forKey: Key.sounds) }
    }
    var haptics: Bool {
        didSet { defaults.set(haptics, forKey: Key.haptics) }
    }
    var reduceMotion: Bool {
        didSet { defaults.set(reduceMotion, forKey: Key.reduceMotion) }
    }
    /// 普通模式当前胶片模拟（nil = 无滤镜；Web 选择器只选卷，去滤镜在详情页做）。
    var normalFilmSimID: String? {
        didSet {
            if let normalFilmSimID {
                defaults.set(normalFilmSimID, forKey: Key.normalFilmSimID)
            } else {
                defaults.removeObject(forKey: Key.normalFilmSimID)
            }
        }
    }
    /// 普通模式实况开关（决策 #2）。
    var normalLiveOn: Bool {
        didSet { defaults.set(normalLiveOn, forKey: Key.normalLiveOn) }
    }
    /// 普通模式半格开关（true = 半格相机；Web 存 "twin"/"full" 字符串，原生侧归一为 Bool）。
    var normalHalfMode: Bool {
        didSet { defaults.set(normalHalfMode, forKey: Key.normalHalfMode) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.languagePref = defaults.string(forKey: Key.language) ?? "system"
        self.themeRaw = defaults.string(forKey: Key.theme) ?? AppTheme.system.rawValue
        self.accentRaw = defaults.string(forKey: Key.accent) ?? AppAccent.default.rawValue
        self.freeAdvance = defaults.bool(forKey: Key.freeAdvance)
        self.recordLocation = defaults.object(forKey: Key.recordLocation) as? Bool ?? true
        self.saveToSystem = defaults.bool(forKey: Key.saveToSystem)
        self.sounds = defaults.object(forKey: Key.sounds) as? Bool ?? true
        self.haptics = defaults.object(forKey: Key.haptics) as? Bool ?? true
        self.reduceMotion = defaults.bool(forKey: Key.reduceMotion)
        self.normalFilmSimID = defaults.string(forKey: Key.normalFilmSimID)
        self.normalLiveOn = defaults.bool(forKey: Key.normalLiveOn)
        self.normalHalfMode = defaults.bool(forKey: Key.normalHalfMode)
    }

    var theme: AppTheme {
        get { AppTheme(rawValue: themeRaw) ?? .system }
        set { themeRaw = newValue.rawValue }
    }

    var accent: AppAccent {
        get { AppAccent(rawValue: accentRaw) ?? .default }
        set { accentRaw = newValue.rawValue }
    }

    /// 最终生效语言（手动选择优先，否则跟随系统映射）。
    var resolvedLanguage: AppLanguage {
        LanguageResolver.resolve(manual: languagePref)
    }

    /// 注入 `.environment(\.locale, …)` 的 Locale。
    /// 注意：跟随系统且系统语言不受支持时按 Web 语义回退英文（界面语言层面），
    /// 区域格式（日期/数字）同样跟随该语言，与 Web 端 Intl 行为一致。
    var resolvedLocale: Locale {
        Locale(identifier: resolvedLanguage.rawValue)
    }
}
