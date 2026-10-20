//
//  NormalCameraView.swift
//  IFC Cam
//
//  普通模式拍摄页（§3.1）：顶栏（闪光灯/实况/半格）→ 取景器 → 底栏三段
//  （相册缩略图 / 快门 / 胶片模拟入口）。非破坏性存储：原图 + 滤镜参数（决策 #8）。
//  取景画面、快门手感、半格同格选择页待真机/待专项；此处为可点通的骨架：
//  快门产出占位照片入库，左下缩略图即时更新，失败语义留待可靠保存接入。
//

import SwiftUI

struct NormalCameraView: View {
    private enum FlashMode: String {
        case auto, on, off
    }

    @Environment(MockRollStore.self) private var store
    @State private var flash: FlashMode = .auto
    @State private var liveOn = false       // 实况占位（约 3 秒视频待接入，决策 #2）
    @State private var halfOn = false       // 半格·随拍随记占位（同格选择页待专项，§3.1）
    @State private var filmSim: FilmStock?  // 胶片模拟：所见即所得预览待接入实时渲染
    @State private var showSimPicker = false
    @State private var savedPulse = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            bottomBar
        }
        .background(Color(.systemBackground))
        .navigationTitle("home.modeNormal")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("camera.filmSim", isPresented: $showSimPicker, titleVisibility: .visible) {
            Button("camera.noFilter") { filmSim = nil }
            ForEach(FilmStock.freeStocks) { stock in
                Button(stock.displayName) { filmSim = stock }
            }
            Button("common.cancel", role: .cancel) {}
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack {
            Button { cycleFlash() } label: {
                Label(flashTitle, systemImage: flashIcon)
                    .labelStyle(.iconOnly)
            }
            Spacer()
            Toggle(isOn: $liveOn) {
                Text("camera.live")
            }
            .toggleStyle(.button)
            .fixedSize()
            Spacer()
            Toggle(isOn: $halfOn) {
                Text("camera.half")
            }
            .toggleStyle(.button)
            .fixedSize()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var flashTitle: LocalizedStringKey {
        switch flash {
        case .auto: "camera.flashAuto"
        case .on: "camera.flashOn"
        case .off: "camera.flashOff"
        }
    }

    private var flashIcon: String {
        switch flash {
        case .auto: "bolt.badge.automatic"
        case .on: "bolt.fill"
        case .off: "bolt.slash"
        }
    }

    private func cycleFlash() {
        switch flash {
        case .auto: flash = .on
        case .on: flash = .off
        case .off: flash = .auto
        }
    }

    // MARK: - 取景器（待真机：AVFoundation 实时取景 + 对焦/EV 手势 + 变焦刻度）

    private var viewfinder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(.black.gradient)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
            VStack(spacing: 8) {
                Image(systemName: "camera.viewfinder")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.6))
                Text("camera.viewfinderPlaceholder")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                Text("camera.focusHint")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.4))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if let filmSim {
                Text(filmSim.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: .capsule)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
    }

    // MARK: - 底栏（左：相册缩略图 / 中：快门 / 右：胶片模拟入口）

    private var bottomBar: some View {
        HStack {
            NavigationLink(value: AppRoute.gallery) {
                LastPhotoThumbnail(photo: store.library.first)
            }
            .frame(width: 64)
            .accessibilityIdentifier("camera.galleryLink")

            Spacer()

            Button { shoot() } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.primary, lineWidth: 4)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(savedPulse ? Color.accentColor : Color.primary)
                        .frame(width: 56, height: 56)
                }
            }
            .accessibilityLabel("camera.shutter")
            .accessibilityIdentifier("camera.shutter")

            Spacer()

            Button { showSimPicker = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "camera.filters")
                        .font(.title2)
                    Text("camera.filmSim")
                        .font(.caption2)
                }
                .frame(width: 64)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private func shoot() {
        // 待接入：原子写入 + 事务的可靠保存（计划 F1 验证成果）；保存中防重复、失败明确提示。
        store.captureNormal(filmSimID: filmSim?.id)
        withAnimation(.easeInOut(duration: 0.25)) {
            savedPulse = true
        } completion: {
            savedPulse = false
        }
    }
}

private struct LastPhotoThumbnail: View {
    let photo: MockPhoto?

    var body: some View {
        Group {
            if let photo {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hue: photo.hue, saturation: 0.5, brightness: 0.8).gradient)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(.tertiarySystemFill))
                    .overlay {
                        Image(systemName: "photo.on.rectangle")
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: 48, height: 48)
    }
}

#Preview {
    NavigationStack {
        NormalCameraView()
    }
    .environment(MockRollStore.preview)
    .environment(AppSettings())
}
