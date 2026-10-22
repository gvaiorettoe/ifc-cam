//
//  PhotoShareSheet.swift
//  IFC Cam
//
//  图库/详情页分享成片：全分辨率成片落 tmp 文件后走系统分享面板
//  （UIActivityViewController 的 SwiftUI 封装 + 成片准备助手）。
//

import SwiftUI
import UIKit

/// 系统分享面板的 SwiftUI 封装。
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 分享前准备：逐张取全分辨率成片（命中落盘缓存则直读）写入 tmp 目录，产出可分享的文件 URL。
enum PhotoSharePreparation {
    /// 逐张准备成片文件；已存在的同名 tmp 文件直接复用。
    @MainActor
    static func prepareFiles(for records: [PhotoRecord],
                             library: NormalPhotoLibrary) async throws -> [URL] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifc-share", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        urls.reserveCapacity(records.count)
        for record in records {
            let data = try await library.finalImageData(for: record)
            let url = directory.appendingPathComponent("ifc-photo-\(record.id).heic")
            try data.write(to: url, options: .atomic)
            urls.append(url)
        }
        return urls
    }
}
