//
//  LatentPeekView.swift
//  IFC Cam
//
//  暗袋探视 / 掀盖验卷（决策 #30）：未冲扫胶卷的唯一内容入口。
//  拟物暗房包装（适度：仅本入口用暗房意象）+ 玻璃材质卡片（§306），
//  弹窗提示未显影，仅呈现原始未调色、低饱和压暗的潜影微缩底片条，
//  并叠「未显影」印章——严禁展示调色成片。
//  底片来源为 PhotoStore 原图，经 CGImageSource 降采样，绝不读全分辨率。
//

import SwiftUI

struct LatentPeekView: View {
    let rollID: Int64

    @Environment(RollLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    /// 已拍画格（seq 序）：潜影条只含已曝光帧。
    private var exposed: [Frame] {
        library.frames(rollID: rollID).filter { $0.photoID != nil }
    }

    var body: some View {
        ZStack {
            // 暗房底（适度拟物：纯黑 + 一点安全灯暗红）
            Color.black.ignoresSafeArea()
            RadialGradient(
                colors: [Color(red: 0.35, green: 0.08, blue: 0.05).opacity(0.35), .clear],
                center: .top, startRadius: 20, endRadius: 420
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                Label("rollDetail.peekTitle", systemImage: "eye.trianglebadge.exclamationmark")
                    .font(.headline)

                Text("rollDetail.peekWarning")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                latentStrip
                    .overlay {
                        UndevelopedStamp()
                            .allowsHitTesting(false)
                    }

                Button("common.done") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .padding(.horizontal, 24)
            .accessibilityIdentifier("rollDetail.peek")
        }
        .presentationBackground(.black)
    }

    /// 潜影微缩底片条：原图降采样 + 低饱和压暗；序号与格位标注。
    private var latentStrip: some View {
        Group {
            if exposed.isEmpty {
                Text("rollDetail.peekEmpty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 120)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(exposed, id: \.id) { frame in
                            LatentThumb(photoID: frame.photoID!, seq: frame.seq, slot: frame.halfSlot ?? "A")
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                }
                .frame(height: 140)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("rollDetail.peekStrip")
            }
        }
    }
}

/// 单张潜影：PhotoStore 原图 → 降采样缩略 → 低饱和/压暗（绝不调色成片）。
private struct LatentThumb: View {
    let photoID: String
    let seq: Int
    let slot: String

    @Environment(RollLibrary.self) private var library
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    // 潜影观感：低饱和、压暗、略降对比——明示「未显影」
                    .saturation(0.35)
                    .contrast(0.9)
                    .brightness(-0.06)
            } else {
                Rectangle()
                    .fill(.white.opacity(0.06))
            }
            Text(slot == "B" ? "\(seq)B" : "\(seq)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))
                .padding(3)
        }
        .frame(width: 72, height: 108)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: photoID) {
            let photoStore = library.photoStore
            let decoded = await Task.detached(priority: .userInitiated) {
                guard let record = try? photoStore.photo(id: photoID),
                      let data = try? photoStore.loadData(record) else { return nil as UIImage? }
                return DownsampledImage.uiImage(data: data, maxPixelSize: 240)
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
        }
    }
}

/// 「未显影」印章：斜压的红框印章，叠在潜影条上。
private struct UndevelopedStamp: View {
    var body: some View {
        Text("rollDetail.peekStamp")
            .font(.title3.weight(.bold))
            .tracking(4)
            .foregroundStyle(Color(red: 0.85, green: 0.22, blue: 0.18))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color(red: 0.85, green: 0.22, blue: 0.18), lineWidth: 2.5)
            }
            .rotationEffect(.degrees(-12))
            .opacity(0.9)
            .accessibilityIdentifier("rollDetail.peekStamp")
    }
}
