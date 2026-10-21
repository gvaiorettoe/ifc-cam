//
//  RollDetailView.swift
//  IFC Cam
//
//  卷内浏览（拉卷，§3.4/决策 #11）：横向拉卷，画格同高、宽度随照片比例，
//  齿孔在上下两边，序号 1…N 固定不可乱序；底部缩略导航。
//  底片可见性（决策 #30）：未冲扫的卷不展开底片，仅显示暗袋提示
//  （「暗袋探视 / 掀盖验卷」潜影入口为后续专项）。
//  半格排版铁律（横拍上图下文/竖拍左图右文、照片不裁切）属成片排版专项，
//  骨架拉卷内半格以 A/B 并排占位。
//

import SwiftUI

struct RollDetailView: View {
    let rollID: UUID

    @Environment(MockRollStore.self) private var store
    @ScaledMetric(relativeTo: .caption2) private var filmTrackHeight: CGFloat = 270

    private var roll: MockRoll? {
        store.roll(id: rollID)
    }

    var body: some View {
        Group {
            if let roll {
                switch roll.status {
                case .developed:
                    filmStrip(roll)
                case .shooting, .developing:
                    darkbagNotice(roll)
                }
            } else {
                ContentUnavailableView("film.rollMissing", systemImage: "film")
            }
        }
        .navigationTitle(roll?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 横向拉卷

    @ViewBuilder
    private func filmStrip(_ roll: MockRoll) -> some View {
        let exposed = exposedFrames(roll)
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ZStack {
                    Color(.black.opacity(0.92))
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(exposed) { frame in
                                FrameCell(frame: frame, halfFormat: roll.format == .twin)
                                    .id(frame.id)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                    }
                    .frame(height: filmTrackHeight)
                    .overlay(alignment: .top) { SprocketStrip() }
                    .overlay(alignment: .bottom) { SprocketStrip() }
                }
                .frame(maxHeight: .infinity)

                Text("rollDetail.hint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)

                // 底部缩略导航：点按跳转，序号固定不可乱序（§3.4）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(exposed) { frame in
                            Button {
                                withAnimation {
                                    proxy.scrollTo(frame.id, anchor: .center)
                                }
                            } label: {
                                Text(frameLabel(frame))
                                    .font(.caption2.monospacedDigit())
                                    .frame(width: 36, height: 28)
                                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
        }
        .background(Color(.systemBackground))
    }

    /// 已曝光画格（含提前封卷的半格空白 B）；空尾格不展示。
    private func exposedFrames(_ roll: MockRoll) -> [MockFrame] {
        let lastExposed = roll.frames.lastIndex { $0.hasPhoto } ?? -1
        guard lastExposed >= 0 else { return [] }
        return Array(roll.frames[...lastExposed])
    }

    private func frameLabel(_ frame: MockFrame) -> String {
        "\(frame.seq)"
    }

    // MARK: - 暗袋（决策 #30）

    @ViewBuilder
    private func darkbagNotice(_ roll: MockRoll) -> some View {
        ContentUnavailableView {
            Label("rollDetail.darkbagTitle", systemImage: "bag.fill")
        } description: {
            Text("rollDetail.darkbagHint")
        } actions: {
            // 「暗袋探视 / 掀盖验卷」潜影微缩底片入口为后续专项（拟物暗房包装 + 未显影印章）
            Button("rollDetail.peekEntry") {}
                .disabled(true)
        }
    }
}

/// 齿孔条（上下两边，决策 #11）。
private struct SprocketStrip: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<40, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.white.opacity(0.75))
                    .frame(width: 12, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// 单个画格：整格一张照片；半格 A/B 并排（提前封卷 B 留白为空白占位，§5.3）。
private struct FrameCell: View {
    let frame: MockFrame
    let halfFormat: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                PhotoSlot(photo: frame.photoA, label: halfFormat ? "A" : nil)
                if halfFormat {
                    PhotoSlot(photo: frame.photoB, label: "B")
                }
            }
            .frame(height: 180)

            Text(label)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))

            if let note = frame.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            if let archiveNote = frame.archiveNote {
                Text("rollDetail.archiveNote \(archiveNote)")
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 20)
        .accessibilityIdentifier("rollDetail.frame.\(frame.seq)")
    }

    private var label: String {
        halfFormat ? "\(frame.seq)A · \(frame.seq)B" : "\(frame.seq)"
    }
}

private struct PhotoSlot: View {
    let photo: MockPhoto?
    let label: String?

    var body: some View {
        ZStack {
            if let photo {
                // 待接入：成片缩略图（thumbs 缓存可重建，铁律③）
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hue: photo.hue, saturation: 0.5, brightness: 0.8).gradient)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(.white.opacity(0.08))
                    .overlay {
                        Text("rollDetail.blank")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                    }
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .overlay(alignment: .topLeading) {
            if let label {
                Text(label)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(4)
            }
        }
    }
}

#Preview("已成片") {
    NavigationStack {
        RollDetailView(rollID: MockRollStore.preview.rolls.first { $0.status == .developed }!.id)
    }
    .environment(MockRollStore.preview)
    .environment(AppSettings())
}

#Preview("暗袋") {
    NavigationStack {
        RollDetailView(rollID: MockRollStore.preview.activeRoll!.id)
    }
    .environment(MockRollStore.preview)
    .environment(AppSettings())
}
