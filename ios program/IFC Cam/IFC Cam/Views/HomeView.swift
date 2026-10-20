//
//  HomeView.swift
//  IFC Cam
//
//  首页：普通/胶片两种模式卡片 + 相册/胶卷册/设置入口。
//  拍摄中卷的余量常显于胶片卡（§5.5：余量常显放首页，不依赖灵动岛）。
//  骨架用系统语义色与圆角卡片；模式插画（U1 取景/胶片意象）为后续专项。
//  注意：跨视图传文案一律用 LocalizedStringKey 而非 String，
//  否则 `.environment(\.locale, …)` 手动切语言时不会跟随刷新。
//

import SwiftUI

struct HomeView: View {
    @Environment(MockRollStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("home.slogan")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 12) {
                    NavigationLink(value: AppRoute.normalCamera) {
                        ModeCard(
                            title: "home.modeNormal",
                            subtitle: "home.modeNormalDesc",
                            systemImage: "camera.fill"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.normalCard")

                    NavigationLink(value: store.activeRoll.map { AppRoute.filmCamera($0.id) } ?? .filmPicker) {
                        ModeCard(
                            title: "home.modeFilm",
                            subtitle: "home.modeFilmDesc",
                            systemImage: "film.stack"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.filmCard")
                }

                if let roll = store.activeRoll {
                    ActiveRollBanner(roll: roll)
                }

                VStack(spacing: 0) {
                    EntryRow(title: "home.album", systemImage: "photo.on.rectangle.angled", route: .gallery, identifier: "home.entry.gallery")
                    Divider().padding(.leading, 52)
                    EntryRow(title: "home.shelf", systemImage: "film.stack", route: .shelf, identifier: "home.entry.shelf")
                    Divider().padding(.leading, 52)
                    EntryRow(title: "home.settings", systemImage: "gear", route: .settings, identifier: "home.entry.settings")
                }
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
            }
            .padding()
        }
        .background(Color(.systemBackground))
        .navigationTitle("home.title")
    }
}

private struct ModeCard: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.tint)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }
}

/// 拍摄中卷余量横幅（首页常显）。
private struct ActiveRollBanner: View {
    let roll: MockRoll

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hue: roll.film.hue, saturation: 0.55, brightness: 0.85))
                .frame(width: 12, height: 12)
            Text(roll.film.displayName)
                .font(.subheadline.weight(.medium))
            Spacer()
            // 复数待 String Catalog 变体（one/other）
            Text("roll.shots \(roll.shotCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("roll.remaining \(max(roll.photoCapacity - roll.shotCount, 0))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemBackground), in: .rect(cornerRadius: 12))
    }
}

private struct EntryRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let route: AppRoute
    let identifier: String

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .frame(width: 28)
                    .foregroundStyle(.tint)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding()
            // 命中区覆盖整行（含 padding）；accessibilityIdentifier 只能加在
            // NavigationLink 上——加在外层自定义视图上会导致链接可查找但点按不触发。
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    NavigationStack {
        HomeView()
    }
    .environment(MockRollStore.preview)
    .environment(AppSettings())
}

#Preview("空状态") {
    NavigationStack {
        HomeView()
    }
    .environment(MockRollStore())
    .environment(AppSettings())
}
