//
//  LivePhotoExporter.swift
//  IFC Cam
//
//  Live Photo 双轨导出（决策 #2 / #32）：
//  ① 系统相册轨——标准 Live Photo 成对资源（照片 + pairedVideo），
//     系统 Photos 里可长按播放；经 SystemPhotoLibrary 抽象，测试用假库。
//  ② 社交轨——「高画质 3 秒无缝循环视频 (MP4)」：源实况视频循环铺满目标时长，
//     结尾与开头做交叉淡化，使首尾相接（播放器循环时不跳变）；静音导出，
//     规避微信/小红书对 Live Photo 的兼容限制。
//
//  注意：导出的是存储时的配对视频原色画面；视频帧级胶片调色管线未接，
//  接入后此处输入换为调色后视频即可，导出双轨逻辑不变。
//

import AVFoundation
import Foundation

enum LivePhotoExportError: Error, Equatable {
    case permissionDenied
    case sourceVideoMissing
    case exportFailed(String)
}

// MARK: - ① 系统相册轨

struct LivePhotoExporter: Sendable {
    let library: any SystemPhotoLibrary

    /// 标准 Live Photo 写入系统相册；albumID 非 nil 时同时归入该相册（整卷导出复用）。
    func saveToSystemAlbum(photoURL: URL, videoURL: URL, albumID: String? = nil) async throws {
        guard await library.ensureAddPermission() else {
            throw LivePhotoExportError.permissionDenied
        }
        try await library.addLivePhoto(photoURL: photoURL, videoURL: videoURL, toAlbumID: albumID)
    }
}

// MARK: - ② 社交轨：3 秒无缝循环 MP4

enum LiveLoopVideoMaker {

    /// 把源实况视频做成 targetDuration 秒的无缝循环 MP4：
    /// 源视频循环铺满全长，末尾 crossfade 秒淡入片头内容，首尾相接。
    /// 输出静音（社交平台循环短片惯例）；H.264 MP4 高画质。
    static func makeLoopingMP4(
        sourceURL: URL,
        outputURL: URL,
        targetDuration: Double = 3.0,
        crossfade: Double = 0.4
    ) async throws {
        let source = AVURLAsset(url: sourceURL)
        guard let sourceTrack = try await source.loadTracks(withMediaType: .video).first else {
            throw LivePhotoExportError.sourceVideoMissing
        }
        let sourceDuration = try await source.load(.duration)
        guard sourceDuration.isValid, sourceDuration.seconds > 0 else {
            throw LivePhotoExportError.sourceVideoMissing
        }

        let timescale: CMTimeScale = 600
        let total = CMTime(seconds: targetDuration, preferredTimescale: timescale)
        let fade = CMTime(seconds: Swift.min(crossfade, targetDuration / 2), preferredTimescale: timescale)
        let fadeStart = total - fade

        let composition = AVMutableComposition()
        guard let trackA = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let trackB = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw LivePhotoExportError.exportFailed("无法创建合成轨道")
        }
        let renderSize = try await sourceTrack.load(.naturalSize)
        let preferredTransform = try await sourceTrack.load(.preferredTransform)
        trackA.preferredTransform = preferredTransform
        trackB.preferredTransform = preferredTransform

        // 主轨：源视频循环铺满 [0, total)
        let fullRange = CMTimeRange(start: .zero, duration: sourceDuration)
        var cursor = CMTime.zero
        while cursor < total {
            let remaining = total - cursor
            let segment = CMTimeRange(
                start: .zero,
                duration: remaining < sourceDuration ? remaining : sourceDuration
            )
            try trackA.insertTimeRange(segment, of: sourceTrack, at: cursor)
            cursor = cursor + segment.duration
            if segment.duration < fullRange.duration { break }
        }
        // 叠轨：片头前 fade 秒贴到 [fadeStart, total)，与主轨尾部交叉淡化实现首尾相接
        let headRange = CMTimeRange(start: .zero, duration: fade)
        try trackB.insertTimeRange(headRange, of: sourceTrack, at: fadeStart)

        // 视频合成指令：[0, fadeStart) 主轨直通；[fadeStart, total) 主轨淡出、叠轨淡入
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)

        let passInstruction = AVMutableVideoCompositionInstruction()
        passInstruction.timeRange = CMTimeRange(start: .zero, duration: fadeStart)
        passInstruction.layerInstructions = [
            AVMutableVideoCompositionLayerInstruction(assetTrack: trackA)
        ]

        let fadeInstruction = AVMutableVideoCompositionInstruction()
        fadeInstruction.timeRange = CMTimeRange(start: fadeStart, duration: fade)
        let rampA = AVMutableVideoCompositionLayerInstruction(assetTrack: trackA)
        rampA.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: fadeInstruction.timeRange)
        let rampB = AVMutableVideoCompositionLayerInstruction(assetTrack: trackB)
        rampB.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: fadeInstruction.timeRange)
        fadeInstruction.layerInstructions = [rampA, rampB]

        videoComposition.instructions = [passInstruction, fadeInstruction]

        // 导出
        try? FileManager.default.removeItem(at: outputURL)
        guard let session = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw LivePhotoExportError.exportFailed("无法创建导出会话")
        }
        session.videoComposition = videoComposition
        if #available(iOS 18.0, *) {
            try await session.export(to: outputURL, as: .mp4)
        } else {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                session.outputURL = outputURL
                session.outputFileType = .mp4
                session.exportAsynchronously {
                    if let error = session.error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume()
                    }
                }
            }
        }
    }
}
