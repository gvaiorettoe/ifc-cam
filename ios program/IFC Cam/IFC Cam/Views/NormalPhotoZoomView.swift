import SwiftUI

/// 相册详情的照片手势：双指缩放、放大后拖动；原尺寸向下快滑返回相册。
struct NormalPhotoZoomView: View {
    let record: PhotoRecord
    let isCurrent: Bool
    @Binding var pagingLocked: Bool
    let dismiss: () -> Void

    @State private var scale: CGFloat = 1
    @State private var anchor: UnitPoint = .center
    @State private var offset: CGSize = .zero
    @GestureState private var liveMagnification: CGFloat = 1
    @GestureState private var liveDrag: CGSize = .zero

    private var effectiveScale: CGFloat { scale * liveMagnification }

    var body: some View {
        GeometryReader { geometry in
            NormalPhotoImage(record: record,
                             maxPixelSize: isCurrent ? (scale > 1.5 ? 2400 : 1200) : 720,
                             contentMode: .fit,
                             useFinal: isCurrent && scale > 2.5)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(.black)
                .scaleEffect(effectiveScale, anchor: anchor)
                .offset(displayOffset)
                .contentShape(Rectangle())
                .simultaneousGesture(pinch)
                .simultaneousGesture(drag(in: geometry.size), including: scale <= 1.01 ? .all : .none)
                .highPriorityGesture(drag(in: geometry.size), including: scale > 1.01 ? .all : .none)
        }
        .clipped()
        .onChange(of: scale) { _, newScale in
            if isCurrent { pagingLocked = newScale > 1.01 }
        }
        .onChange(of: isCurrent) { _, current in
            if !current {
                scale = 1
                offset = .zero
            }
        }
    }

    private var displayOffset: CGSize {
        if scale > 1.01 {
            return CGSize(width: offset.width + liveDrag.width,
                          height: offset.height + liveDrag.height)
        }
        let downward = liveDrag.height > 0 && liveDrag.height > abs(liveDrag.width) * 1.2
        return CGSize(width: 0, height: downward ? liveDrag.height * 0.55 : 0)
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

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($liveDrag) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                if scale <= 1.01 {
                    let vertical = value.translation.height > abs(value.translation.width) * 1.2
                    if vertical && value.translation.height > 70 &&
                        value.predictedEndTranslation.height > 170 {
                        dismiss()
                    }
                } else {
                    let limitX = size.width * (scale - 1) / 2
                    let limitY = size.height * (scale - 1) / 2
                    withAnimation(.snappy(duration: 0.2)) {
                        offset.width = min(max(offset.width + value.translation.width, -limitX), limitX)
                        offset.height = min(max(offset.height + value.translation.height, -limitY), limitY)
                    }
                }
            }
    }
}
