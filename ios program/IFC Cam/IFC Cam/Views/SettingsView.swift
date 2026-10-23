//
//  SettingsView.swift
//  IFC Cam
//
//  设置页：主题（跟随系统/奶油胶片/午夜暗房）、强调色、语言（跟随系统+五语言，
//  手动选择持久化并即时生效）、拍摄（免过片/记录地点/写入系统相册占位）、
//  反馈（拟音/震动/减少动画，§5.4）与云同步说明（决策 #5）。
//

import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("settings.appearance") {
                Picker("settings.theme", selection: $settings.themeRaw) {
                    Text("common.followSystem").tag(AppTheme.system.rawValue)
                    Text("theme.cream").tag(AppTheme.cream.rawValue)
                    Text("theme.darkroom").tag(AppTheme.darkroom.rawValue)
                }
                accentPicker
            }

            Section("settings.language") {
                Picker("settings.language", selection: $settings.languagePref) {
                    Text("common.followSystem").tag("system")
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language.rawValue)
                    }
                }
            }

            Section {
                Toggle("settings.freeAdvance", isOn: $settings.freeAdvance)
                Toggle("settings.recordLocation", isOn: $settings.recordLocation)
                Toggle("settings.saveToSystem", isOn: $settings.saveToSystem)
            } header: {
                Text("settings.camera")
            } footer: {
                Text("settings.freeAdvanceDesc")
            }

            Section("settings.feedback") {
                Toggle("settings.sounds", isOn: $settings.sounds)
                Toggle("settings.haptics", isOn: $settings.haptics)
                Toggle("settings.reduceMotion", isOn: $settings.reduceMotion)
            }

            Section {
                Text("settings.cloudNote")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // 账号与同步（计划 E 客户端；游客默认不触网）
                NavigationLink(value: AppRoute.accountSync) {
                    Text("settings.accountSync")
                }
                .accessibilityIdentifier("settings.accountSync")
                LabeledContent("settings.version", value: "0.1.0")
            } header: {
                Text("settings.about")
            }

            // 调试入口：真机拍摄与可靠保存验证（计划 F Step 3 harness）。
            Section {
                NavigationLink(value: AppRoute.lab) {
                    Text("settings.lab")
                }
                .accessibilityIdentifier("settings.lab")
            }
        }
        .navigationTitle("settings.title")
    }

    /// 强调色色板（决策 #9）；选中打勾。
    private var accentPicker: some View {
        @Bindable var settings = settings
        return VStack(alignment: .leading, spacing: 8) {
            Text("settings.accent")
            HStack(spacing: 14) {
                ForEach(AppAccent.allCases) { accent in
                    Button {
                        settings.accentRaw = accent.id
                    } label: {
                        ZStack {
                            Circle()
                                .fill(accent.color ?? Color(.systemGray3))
                                .frame(width: 26, height: 26)
                            if settings.accentRaw == accent.id {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(accentName(accent)))
                }
            }
            Text("settings.accentHint")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func accentName(_ accent: AppAccent) -> LocalizedStringKey {
        switch accent {
        case .default: "accent.default"
        case .mistBlue: "accent.blue"
        case .pineGreen: "accent.green"
        case .mutedPlum: "accent.plum"
        case .clayRed: "accent.coral"
        case .slate: "accent.slate"
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environment(AppSettings())
}
