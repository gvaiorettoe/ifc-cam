//
//  HomeView.swift
//  IFC Cam
//
//  首页：普通/胶片两种模式卡片 + 回忆卡 + 相册/胶卷册/设置入口。
//  拍摄中卷的余量常显于胶片卡（§5.5：余量常显放首页，不依赖灵动岛）。
//  回忆卡（Web home-memory-card 对应）：显示最近一组按日分组的回忆封面，
//  空库保留可见入口；数据只读 NormalPhotoLibrary，不改原图。
//  模式卡配色（2026-10-21 用户裁决）：两张卡统一跟随主题——浅色都浅、
//  深色都深，胶片卡不再固定深色；模式区分只靠插画内容与文案。
//  模式插画与入口图标使用 HomeLineArt 矢量线稿（U1/U6）。
//  注意：跨视图传文案一律用 LocalizedStringKey 而非 String，
//  否则 `.environment(\.locale, …)` 手动切语言时不会跟随刷新。
//

import SwiftUI

enum HomePalette {
    static let background = dynamic(light: 0xF8F4E9, dark: 0x121212)
    static let card = dynamic(light: 0xFFFDF6, dark: 0x1C1C1E)
    static let accent = dynamic(light: 0x42678B, dark: 0xE8B34B)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

struct HomeView: View {
    @Environment(RollLibrary.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(NormalPhotoLibrary.self) private var normalPhotos

    private var accent: Color {
        settings.accent.color ?? HomePalette.accent
    }

    /// 首页回忆卡取最近一组（Web 基线：今天之前的照片按日分组）。
    private var latestMemory: MemoryGroup? {
        MemoryGrouper.groups(from: normalPhotos.photos).first
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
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
                                    artwork: .normalMode,
                                    availableWidth: proxy.size.width,
                                    availableHeight: UIScreen.main.bounds.height,
                                    accent: accent
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.normalCard")

                            NavigationLink(value: library.activeRoll.map { AppRoute.filmCamera($0.requireID) } ?? .filmPicker) {
                                ModeCard(
                                    title: "home.modeFilm",
                                    subtitle: "home.modeFilmDesc",
                                    artwork: .filmMode,
                                    availableWidth: proxy.size.width,
                                    availableHeight: UIScreen.main.bounds.height,
                                    accent: accent
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.filmCard")

                            NavigationLink(value: AppRoute.memories) {
                                MemoryCard(
                                    group: latestMemory,
                                    availableHeight: UIScreen.main.bounds.height,
                                    accent: accent
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.memoryCard")
                        }

                        if let roll = library.activeRoll {
                            ActiveRollBanner(roll: roll, stock: library.stock(for: roll))
                        }
                    }
                    .padding()
                }

                Divider()
                HStack(spacing: 0) {
                    EntryRow(title: "home.album", icon: .album, route: .gallery, identifier: "home.entry.gallery", accent: accent)
                    EntryRow(title: "home.shelf", icon: .shelf, route: .shelf, identifier: "home.entry.shelf", accent: accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(HomePalette.background)
            }
        }
        .background(HomePalette.background)
        .navigationTitle("home.title")
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) {
                    settingsButton
                }
                // 避免系统椭圆玻璃底与自定义圆形底叠加。
                // 来源：https://github.com/conorluddy/LiquidGlassReference#part-3-navigation--toolbars
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    settingsButton
                }
            }
        }
    }

    private var settingsButton: some View {
        NavigationLink(value: AppRoute.settings) {
            // 只保留一个 38 点圆形底；44 点命中区随按钮整体下移。
            Image(systemName: "gearshape")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Circle())
        .offset(y: 6)
        .accessibilityLabel("home.settings")
        .accessibilityIdentifier("home.entry.settings")
    }
}

private struct ModeCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let artwork: HomeLineArtKind
    let availableWidth: CGFloat
    let availableHeight: CGFloat
    let accent: Color

    private var artworkSize: CGSize {
        if dynamicTypeSize.isAccessibilitySize {
            return CGSize(width: 88, height: 64)
        }
        if availableWidth <= 430 {
            return CGSize(width: 118, height: 82)
        }
        return CGSize(width: 146, height: 108)
    }

    private var minimumHeight: CGFloat {
        availableHeight <= 820 ? 125 : 157
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .padding(.trailing, artworkSize.width)
            Spacer(minLength: 12)
            Text(title)
                .font(.title2)
                .foregroundStyle(Color.primary)
                .padding(.trailing, 32)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 23)
        .padding(.vertical, 21)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .background(HomePalette.card, in: .rect(cornerRadius: 19))
        .overlay(alignment: .topTrailing) {
            HomeLineArtView(kind: artwork, size: artworkSize)
                .foregroundStyle(artwork == .filmMode ? accent : Color.primary)
                .opacity(artwork == .filmMode ? 0.42 : 0.23)
                .padding(.trailing, 23)
                .padding(.top, 21)
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.right")
                .font(.title3.weight(.medium))
                .foregroundStyle(Color.primary)
                .padding(.trailing, 23)
                .padding(.bottom, 19)
                .accessibilityHidden(true)
        }
    }
}

/// 首页回忆卡（Web home-memory-card 的原生对应）：有回忆时显示最近一组封面与日期，
/// 空库也保留可见入口并显示空态文案；点击进入回忆列表。
private struct MemoryCard: View {
    let group: MemoryGroup?
    let availableHeight: CGFloat
    let accent: Color

    @Environment(\.locale) private var locale

    private var minimumHeight: CGFloat {
        availableHeight <= 820 ? 76 : 88
    }

    var body: some View {
        HStack(spacing: 0) {
            if let cover = group?.photos.first {
                NormalPhotoImage(record: cover, maxPixelSize: 360)
                    .frame(width: 112)
                    .frame(maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("memories")
                    .font(.caption2)
                    .tracking(1)
                    .foregroundStyle(accent)
                if let group {
                    Text(group.day.formatted(
                        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
                    ))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                } else {
                    Text("noMemories")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.title3)
                .foregroundStyle(.secondary)
                .padding(.trailing, 17)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: minimumHeight)
        .background(HomePalette.card, in: .rect(cornerRadius: 17))
    }
}

/// 拍摄中卷余量横幅（首页常显）。
private struct ActiveRollBanner: View {
    let roll: Roll
    let stock: FilmStock

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hue: stock.hue, saturation: 0.55, brightness: 0.85))
                .frame(width: 12, height: 12)
            Text(stock.displayName)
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
        .background(HomePalette.card, in: .rect(cornerRadius: 12))
    }
}

private struct EntryRow: View {
    let title: LocalizedStringKey
    let icon: HomeLineArtKind
    let route: AppRoute
    let identifier: String
    let accent: Color

    var body: some View {
        NavigationLink(value: route) {
            VStack(spacing: 4) {
                HomeLineArtView(kind: icon, size: CGSize(width: 21, height: 21))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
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
    .environment(RollLibrary.preview)
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}

#Preview("空状态") {
    NavigationStack {
        HomeView()
    }
    .environment(RollLibrary.fallback())
    .environment(NormalPhotoLibrary())
    .environment(AppSettings())
}
