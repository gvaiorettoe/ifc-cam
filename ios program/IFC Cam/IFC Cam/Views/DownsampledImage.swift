//
//  DownsampledImage.swift
//  IFC Cam
//
//  降采样图片显示层（任务 A）：CGImageSource 按目标像素直接出缩略图，
//  绝不把全分辨率原图读进内存（设计文档图片纪律）。
//

import ImageIO
import SwiftUI

enum DownsampledImage {

    /// 从文件 URL 降采样出缩略图（随 EXIF 方向转正）。
    nonisolated static func uiImage(url: URL, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(source: source, maxPixelSize: maxPixelSize)
    }

    /// 从内存字节降采样出缩略图。
    nonisolated static func uiImage(data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source: source, maxPixelSize: maxPixelSize)
    }

    nonisolated private static func thumbnail(source: CGImageSource, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init)
    }
}

/// 异步降采样加载的远程/磁盘图片：后台解码，完成后贴图；失败显示占位。
struct DownsampledImageView: View {
    let url: URL
    let maxPixelSize: Int

    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(Color(.tertiarySystemFill))
                    .overlay {
                        if didFail {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
            }
        }
        .task(id: url) {
            image = nil
            didFail = false
            let decoded = await Task.detached(priority: .userInitiated) {
                DownsampledImage.uiImage(url: url, maxPixelSize: maxPixelSize)
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
            didFail = decoded == nil
        }
    }
}
