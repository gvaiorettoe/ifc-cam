import SwiftUI

/// 普通模式照片的可重建显示层；原图和胶片 ID 始终留在 PhotoStore。
struct NormalPhotoImage: View {
    let record: PhotoRecord
    let maxPixelSize: Int
    var contentMode: ContentMode = .fill
    /// true 时显示全分辨率最终成片（CPU 参考管线落盘文件），用于深度放大。
    var useFinal: Bool = false

    /// 半格预览用同一张已解码的图片为留白染色。
    var frostedMargins: Bool = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(NormalPhotoLibrary.self) private var library
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                let photo = Image(uiImage: image).resizable()
                if frostedMargins {
                    photo.aspectRatio(contentMode: contentMode)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if !reduceTransparency {
                                // 系统材质叠在照片底色上，参考 https://github.com/JanGorman/Agrume
                                GeometryReader { proxy in
                                    photo.scaledToFill()
                                        .frame(width: proxy.size.width, height: proxy.size.height)
                                        .clipped()
                                        .saturation(0.55)
                                        .blur(radius: 22, opaque: true)
                                        .overlay { Rectangle().fill(.regularMaterial) }
                                }
                                .accessibilityHidden(true)
                            }
                        }
                } else {
                    photo.aspectRatio(contentMode: contentMode)
                }
            } else {
                Rectangle()
                    .fill(Color(.tertiarySystemFill))
                    .overlay {
                        if didFail {
                            Label("gallery.renderFailed", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
            }
        }
        .clipped()
        .task(id: "\(record.id)-\(record.filmSimID ?? "none")-\(maxPixelSize)-\(useFinal)") {
            image = nil
            didFail = false
            do {
                // 渐进显示：先贴已缓存的小尺寸，再换成目标尺寸/最终成片。
                if useFinal, let cached = library.cachedFinalImageData(for: record) {
                    image = UIImage(data: cached)
                    return
                }
                if maxPixelSize > 720 || useFinal {
                    if let cached = library.cachedImageData(for: record, maxPixelSize: 2400) {
                        image = UIImage(data: cached)
                    } else if let cached = library.cachedImageData(for: record, maxPixelSize: 1200) {
                        image = UIImage(data: cached)
                    } else if let cached = library.cachedImageData(for: record, maxPixelSize: 720) {
                        image = UIImage(data: cached)
                    } else if let cached = library.cachedImageData(for: record, maxPixelSize: 360) {
                        image = UIImage(data: cached)
                    }
                }
                let data = useFinal
                    ? try await library.finalImageData(for: record)
                    : try await library.renderedImageData(for: record, maxPixelSize: maxPixelSize)
                guard !Task.isCancelled else { return }
                image = UIImage(data: data)
                didFail = image == nil
            } catch {
                didFail = image == nil
                print("[NormalPhotoImage] rendering failed: \(error)")
            }
        }
    }
}
