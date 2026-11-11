import AVFoundation
import SwiftUI
import UIKit

/// 相册详情的照片手势：双指缩放、放大后拖动。
/// 1× 不挂任何拖拽——横向翻页交还 TabView（苹果相册行为）；
/// 竖向下滑退出由详情页容器统一处理（跟手渐隐），本视图不参与。
struct NormalPhotoZoomView: View {
    let record: PhotoRecord
    let isCurrent: Bool
    @Binding var pagingLocked: Bool
    /// 旁注卡片里与半格同格页一致：留白用照片自身柔化染色，而不是黑底。
    var frostedMargins = false

    @State private var scale: CGFloat = 1
    @State private var anchor: UnitPoint = .center
    @State private var offset: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1
    @GestureState private var liveDrag: CGSize = .zero
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var livePlayer: AVPlayer?
    @State private var livePressTask: Task<Void, Never>?

    private var effectiveScale: CGFloat { scale * liveMagnification }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
            NormalPhotoImage(record: record,
                             maxPixelSize: isCurrent ? (scale > 1.5 ? 2400 : 1200) : 720,
                             contentMode: .fit,
                             useFinal: isCurrent && scale > 2.5,
                             frostedMargins: frostedMargins)
                .frame(width: geometry.size.width, height: geometry.size.height)
            if let livePlayer {
                LiveMovieSurface(player: livePlayer)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .allowsHitTesting(false)
            }
            }
                .background(frostedMargins ? Color.clear : Color.black)
                .scaleEffect(effectiveScale, anchor: anchor)
                .offset(displayOffset)
                .contentShape(Rectangle())
                .simultaneousGesture(pinch)
                .onLongPressGesture(minimumDuration: 0.2, pressing: { pressing in
                    if pressing {
                        livePressTask?.cancel()
                        livePressTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(200))
                            guard !Task.isCancelled else { return }
                            startLivePlayback()
                        }
                    } else {
                        stopLivePlayback()
                    }
                }, perform: {})
                .highPriorityGesture(drag(in: geometry.size), including: scale > 1.01 ? .all : .none)
        }
        .clipped()
        .onChange(of: scale) { _, newScale in
            if isCurrent { pagingLocked = newScale > 1.01 }
        }
        .onChange(of: isCurrent) { _, current in
            if !current {
                stopLivePlayback()
                scale = 1
                offset = .zero
            }
        }
        .onDisappear { stopLivePlayback() }
    }

    private func startLivePlayback() {
        guard isCurrent, livePlayer == nil,
              let url = library.liveVideoURL(for: record),
              FileManager.default.fileExists(atPath: url.path) else { return }
        let player = AVPlayer(url: url)
        livePlayer = player
        player.play()
    }

    private func stopLivePlayback() {
        livePressTask?.cancel()
        livePressTask = nil
        livePlayer?.pause()
        livePlayer = nil
    }

    private var displayOffset: CGSize {
        guard scale > 1.01 else { return .zero }
        return CGSize(width: offset.width + liveDrag.width,
                      height: offset.height + liveDrag.height)
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($liveMagnification) { value, state, _ in
                state = value.magnification
            }
            .onChanged { value in
                anchor = value.startAnchor
            }
            .onEnded { value in
                withAnimation(.snappy(duration: 0.2)) {
                    scale = min(max(scale * value.magnification, 1), 5)
                    if scale <= 1.01 {
                        scale = 1
                        offset = .zero
                    }
                }
            }
    }

    /// 放大后的平移（带边界回弹）；1× 时整个手势不挂载，横向滑动归 TabView 翻页。
    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($liveDrag) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                let limitX = size.width * (scale - 1) / 2
                let limitY = size.height * (scale - 1) / 2
                withAnimation(.snappy(duration: 0.2)) {
                    offset.width = min(max(offset.width + value.translation.width, -limitX), limitX)
                    offset.height = min(max(offset.height + value.translation.height, -limitY), limitY)
                }
            }
    }
}

/// Video-only surface keeps the existing still-image renderer and zoom gestures.
private struct LiveMovieSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerSurfaceView, context: Context) {
        uiView.playerLayer.player = player
    }
}

private final class PlayerSurfaceView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
