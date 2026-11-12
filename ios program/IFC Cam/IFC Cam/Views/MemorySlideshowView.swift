//
//  MemorySlideshowView.swift
//  IFC Cam
//
//  Ken Burns 回忆幻灯片（回忆六件套 ⑥）：AVAssetWriter 按 KenBurnsSequencer 纯模型
//  逐帧渲染 MP4（画布 1920×1080、每张 3 秒、缓动平移缩放），AVPlayer 播放。
//  入参为降采样图（CGImageSource，绝不读全分辨率）；视觉流畅度待真机。
//  幻灯片视频导出分享本轮不做（计划 E 小册子分享覆盖；列为未来项）。
//

import AVKit
import SwiftUI

struct MemorySlideshowView: View {
    let photos: [PhotoRecord]

    @Environment(NormalPhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var videoURL: URL?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let videoURL {
                SlideshowPlayer(url: videoURL)
                    .ignoresSafeArea()
            } else if failed {
                ContentUnavailableView {
                    Label("memory.slideshowFailed", systemImage: "exclamationmark.triangle")
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            // 与导航栏图标键同为 44pt 玻璃圆（见 TopBarButtons.swift）
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.white)
                    .topBarCircleBackground()
            }
            .buttonStyle(.plain)
            .environment(\.colorScheme, .dark)
            .accessibilityLabel("common.done")
            .accessibilityIdentifier("memory.slideshow.close")
            // 与导航栏按键同位：贴安全区顶、距屏边 16pt
            .padding(.horizontal, 16)
        }
        .task { await render() }
        .onDisappear {
            if let videoURL { try? FileManager.default.removeItem(at: videoURL) }
            videoURL = nil
        }
    }

    /// 降采样加载（1280px 足够 1080p 画布做 Ken Burns 推近）→ 逐帧渲染。
    private func render() async {
        let store = library.store
        let images: [CGImage] = await Task.detached(priority: .userInitiated) {
            photos.compactMap { record in
                guard let store,
                      let data = try? store.loadData(record) else { return nil }
                return DownsampledImage.uiImage(data: data, maxPixelSize: 1280)?.cgImage
            }
        }.value
        guard images.count == photos.count, !images.isEmpty else {
            failed = true
            return
        }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifc-slideshow-\(UUID().uuidString).mp4")
        do {
            try await SlideshowVideoWriter.write(images: images, to: output)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: output)
                return
            }
            videoURL = output
        } catch {
            try? FileManager.default.removeItem(at: output)
            failed = true
        }
    }
}

/// AVPlayerLayer 包装（循环播放）。
private struct SlideshowPlayer: UIViewRepresentable {
    let url: URL

    final class Coordinator {
        var observer: NSObjectProtocol?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        view.player = player
        // 循环：播完回到开头
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main
        ) { _ in
            player.seek(to: .zero)
            player.play()
        }
        player.play()
        return view
    }

    func updateUIView(_ uiView: PlayerView, context: Context) {}

    static func dismantleUIView(_ uiView: PlayerView, coordinator: Coordinator) {
        uiView.player?.pause()
        uiView.player = nil
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
    }
}

private final class PlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var player: AVPlayer? {
        get { (layer as? AVPlayerLayer)?.player }
        set {
            (layer as? AVPlayerLayer)?.player = newValue
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspect
        }
    }
}
