//
//  LocalizationTests.swift
//  IFC CamTests
//
//  语言解析与持久化（语义对齐 Web app/static/js/i18n.js 的 currentLang）：
//  跟随系统回退英文、zh-HK/zh-Hant → 繁中、手动选择优先并持久化。
//

import Foundation
import SwiftUI
import Testing
@testable import IFC_Cam

@Suite("语言解析")
struct LanguageResolverTests {

    @Test("跟随系统：不支持的语言回退英文")
    func unsupportedFallsBackToEnglish() {
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["fr-FR"]) == .en)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["de-DE"]) == .en)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: []) == .en)
        #expect(LanguageResolver.resolve(manual: nil, preferredLanguages: ["es-ES"]) == .en)
    }

    @Test("zh-HK / zh-TW / zh-Hant 映射繁中；其余 zh 映射简中")
    func chineseMapping() {
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-HK"]) == .zhHant)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-TW"]) == .zhHant)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-Hant-MO"]) == .zhHant)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-Hans-CN"]) == .zhHans)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-CN"]) == .zhHans)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["zh-SG"]) == .zhHans)
    }

    @Test("日语与韩语直通")
    func jaKoMapping() {
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["ja-JP"]) == .ja)
        #expect(LanguageResolver.resolve(manual: "system", preferredLanguages: ["ko-KR"]) == .ko)
    }

    @Test("手动选择优先于系统；非法手动值回退系统解析")
    func manualOverridesSystem() {
        #expect(LanguageResolver.resolve(manual: "ko", preferredLanguages: ["zh-Hans-CN"]) == .ko)
        #expect(LanguageResolver.resolve(manual: "zh-Hant", preferredLanguages: ["en-US"]) == .zhHant)
        #expect(LanguageResolver.resolve(manual: "xx-invalid", preferredLanguages: ["ja-JP"]) == .ja)
    }
}

@Suite("设置持久化")
struct AppSettingsPersistenceTests {

    /// 隔离的 UserDefaults suite，避免污染标准设置。
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "ifc-cam-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("默认：跟随系统、主题跟随系统、免过片关闭")
    @MainActor
    func defaults() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.languagePref == "system")
        #expect(settings.theme == .system)
        #expect(settings.freeAdvance == false)
        #expect(settings.recordLocation == true)
        #expect(settings.resolvedLocale.identifier == LanguageResolver.resolveSystem(preferredLanguages: Locale.preferredLanguages).rawValue)
    }

    @Test("语言手动选择持久化：新实例读回并在重启后保留")
    @MainActor
    func languagePersistsAcrossInstances() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppSettings(defaults: defaults)
        first.languagePref = "zh-Hant"

        let second = AppSettings(defaults: defaults)
        #expect(second.languagePref == "zh-Hant")
        #expect(second.resolvedLanguage == .zhHant)
        #expect(second.resolvedLocale.identifier == "zh-Hant")
    }

    @Test("主题/强调色/免过片等开关持久化")
    @MainActor
    func switchesPersist() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppSettings(defaults: defaults)
        first.themeRaw = AppTheme.darkroom.rawValue
        first.accentRaw = AppAccent.pineGreen.rawValue
        first.freeAdvance = true
        first.saveToSystem = true
        first.haptics = false

        let second = AppSettings(defaults: defaults)
        #expect(second.theme == .darkroom)
        #expect(second.theme.colorScheme == .dark)
        #expect(second.accent == .pineGreen)
        #expect(second.freeAdvance == true)
        #expect(second.saveToSystem == true)
        #expect(second.haptics == false)
    }

    @Test("AppLanguage 自名称与 String Catalog 语言标识一致")
    func languageIdentity() {
        #expect(AppLanguage.allCases.map(\.rawValue) == ["zh-Hans", "zh-Hant", "en", "ja", "ko"])
        #expect(AppLanguage.zhHans.displayName == "简体中文")
        #expect(AppLanguage.zhHant.displayName == "繁體中文")
    }
}
