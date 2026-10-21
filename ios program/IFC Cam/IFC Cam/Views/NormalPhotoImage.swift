import SwiftUI

/// 普通模式照片的可重建显示层；原图和胶片 ID 始终留在 PhotoStore。
struct NormalPhotoImage: View {
    let record: PhotoRecord
    let maxPixelSize: Int
    var contentMode: ContentMode = .fill
    /// true 时显示全分辨率最终成片（CPU 参考管线落盘文件），用于深度放大。
    var useFinal: Bool = false

    @Environment(NormalPhotoLibrary.self) private var library
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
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
