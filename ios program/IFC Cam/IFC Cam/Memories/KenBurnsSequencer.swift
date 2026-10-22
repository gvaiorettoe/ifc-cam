//
//  KenBurnsSequencer.swift
//  IFC Cam
//
//  Ken Burns 回忆幻灯片（回忆六件套 ⑥，AVFoundation 原生）：
//  时长/缓动/裁切窗口全部为纯函数模型（本文件），可单测；
//  SlideshowVideoWriter 按模型逐帧渲染 MP4（AVAssetWriter，H.264），
//  MemorySlideshowView 以 AVPlayer 播放。视觉流畅度待真机。
//
//  模型口径：
//  - 每张 3 秒、30fps、画布 1920×1080；相邻照片间无转场叠化（切）；
//  - 每张一个 Ken Burns 窗口：起始/结束裁切矩形在「等比充满画布」约束内
//    缓慢平移+缩放（zoom 1.0→1.12 或反向，方向随格序交替，全确定）；
//  - 缓动 easeInOutCubic；裁切矩形永不越出图片范围。
//

import AVFoundation
import CoreGraphics
import Foundation

/// 幻灯片参数。
struct KenBurnsSpec: Equatable, Sendable {
    var canvas = CGSize(width: 1920, height: 1080)
    var perPhotoDuration: Double = 3.0
    var fps: Int = 30
    /// 缩放幅度（1.0 → zoomOut）。
    var zoomOut: Double = 1.12

    static let `default` = KenBurnsSpec()
}

/// 一张照片的运动窗口（归一化图片坐标 0...1 的裁切矩形）。
struct KenBurnsMotion: Equatable, Sendable {
    let start: CGRect
    let end: CGRect
    let startTime: Double
    let duration: Double

    /// t 时刻的裁切矩形（easeInOutCubic 插值；越界时间钳制）。
    func rect(at time: Double) -> CGRect {
        let raw = (time - startTime) / duration
        let clamped = min(max(raw, 0), 1)
        let eased = KenBurnsSequencer.easeInOutCubic(clamped)
        return CGRect(
            x: start.origin.x + (end.origin.x - start.origin.x) * eased,
            y: start.origin.y + (end.origin.y - start.origin.y) * eased,
            width: start.width + (end.width - start.width) * eased,
            height: start.height + (end.height - start.height) * eased
        )
    }
}

enum KenBurnsSequencer {

    // MARK: - 纯函数模型

    static func easeInOutCubic(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// 总时长（无叠化：张数 × 单张时长）。
    static func totalDuration(photoCount: Int, spec: KenBurnsSpec = .default) -> Double {
        Double(max(photoCount, 0)) * spec.perPhotoDuration
    }

    /// 第 index 张的运动窗口：方向随格序交替（偶数推近+向右下，奇数拉远+向左上），全确定。
    /// 裁切窗口在归一化图片坐标内：等比充满画布 ⇒ 窗口宽高比 = 画布宽高比。
    static func motion(index: Int, imageSize: CGSize, spec: KenBurnsSpec = .default) -> KenBurnsMotion {
        let startTime = Double(index) * spec.perPhotoDuration
        guard imageSize.width > 0, imageSize.height > 0 else {
            return KenBurnsMotion(start: .unitRect, end: .unitRect,
                                  startTime: startTime, duration: spec.perPhotoDuration)
        }
        // 等比充满画布时图片的可见窗口（归一化）：窗口比 = 画布比，取图片短边充满
        let canvasRatio = spec.canvas.width / spec.canvas.height
        let imageRatio = imageSize.width / imageSize.height
        // zoom=1 的基准窗口：全图或按画布比裁中
        let base: CGRect
        if imageRatio > canvasRatio {
            // 图比画布宽：高度撑满，宽度居中裁
            let w = canvasRatio / imageRatio
            base = CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        } else {
            let h = imageRatio / canvasRatio
            base = CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        }
        // 推近窗口：以 zoomOut 分之一缩小，中心先偏左上后偏右下（交替）
        let zoomed = KenBurnsSequencer.zoomRect(base, factor: spec.zoomOut, anchor: index.isMultiple(of: 2) ? .minCorner : .maxCorner)
        let settled = KenBurnsSequencer.zoomRect(base, factor: 1.02, anchor: index.isMultiple(of: 2) ? .maxCorner : .minCorner)
        if index.isMultiple(of: 2) {
            return KenBurnsMotion(start: zoomed, end: settled, startTime: startTime, duration: spec.perPhotoDuration)
        } else {
            return KenBurnsMotion(start: settled, end: zoomed, startTime: startTime, duration: spec.perPhotoDuration)
        }
    }

    private enum Anchor { case minCorner, maxCorner }

    /// 以 anchor 为不动点缩放窗口（归一化坐标内自洽：缩放后永不越界）。
    private static func zoomRect(_ rect: CGRect, factor: Double, anchor: Anchor) -> CGRect {
        let width = rect.width / factor
        let height = rect.height / factor
        switch anchor {
        case .minCorner:
            return CGRect(x: rect.minX, y: rect.minY, width: width, height: height)
        case .maxCorner:
            return CGRect(x: rect.maxX - width, y: rect.maxY - height, width: width, height: height)
        }
    }

    /// 全局时间 → (照片序号, 该张的裁切矩形)。
    static func frameState(at time: Double, imageSizes: [CGSize], spec: KenBurnsSpec = .default) -> (index: Int, rect: CGRect)? {
        guard !imageSizes.isEmpty else { return nil }
        let clamped = min(max(time, 0), totalDuration(photoCount: imageSizes.count, spec: spec) - 0.000_001)
        let index = Int(clamped / spec.perPhotoDuration)
        return (index, motion(index: index, imageSize: imageSizes[index], spec: spec).rect(at: clamped))
    }
}

private extension CGRect {
    static let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
}

// MARK: - 视频写出（AVAssetWriter；模型在上，渲染只是执行）

enum SlideshowWriteError: Error, Equatable {
    case noPhotos
    case writerFailed(String)
}

nonisolated enum SlideshowVideoWriter {

    /// 按 KenBurnsSequencer 模型逐帧渲染 MP4（H.264，静音）。
    /// images[i] 为第 i 张的全尺寸图（调用方降采样到合理尺寸——幻灯片画布 1080p）。
    static func write(images: [CGImage], to outputURL: URL, spec: KenBurnsSpec = .default) async throws {
        guard !images.isEmpty else { throw SlideshowWriteError.noPhotos }
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(url: outputURL, fileType: .mp4)
        let canvas = spec.canvas
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(canvas.width),
            AVVideoHeightKey: Int(canvas.height),
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            ]
        )
        guard writer.canAdd(input) else { throw SlideshowWriteError.writerFailed("无法添加视频轨") }
        writer.add(input)
        guard writer.startWriting() else {
            throw SlideshowWriteError.writerFailed(writer.error?.localizedDescription ?? "startWriting 失败")
        }
        writer.startSession(atSourceTime: .zero)

        let framesPerPhoto = Int(spec.perPhotoDuration * Double(spec.fps))
        let totalFrames = framesPerPhoto * images.count
        var frameIndex = 0
        let timescale: CMTimeScale = CMTimeScale(spec.fps)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "top.ifccam.app.slideshow")) {
                while input.isReadyForMoreMediaData, frameIndex < totalFrames {
                    let photoIndex = frameIndex / framesPerPhoto
                    let timeInPhoto = Double(frameIndex % framesPerPhoto) / Double(spec.fps)
                    let motion = KenBurnsSequencer.motion(index: photoIndex, imageSize: CGSize(
                        width: images[photoIndex].width, height: images[photoIndex].height), spec: spec)
                    let rect = motion.rect(at: motion.startTime + timeInPhoto)
                    autoreleasepool {
                        if let buffer = Self.renderFrame(
                            image: images[photoIndex], crop: rect, canvas: canvas),
                           adaptor.append(buffer, withPresentationTime: CMTime(
                            value: CMTimeValue(frameIndex), timescale: timescale)) {
                            frameIndex += 1
                        } else {
                            frameIndex = totalFrames  // 渲染失败：中止主循环，收尾报错
                        }
                    }
                }
                if frameIndex >= totalFrames {
                    input.markAsFinished()
                    writer.finishWriting {
                        if let error = writer.error {
                            cont.resume(throwing: SlideshowWriteError.writerFailed(error.localizedDescription))
                        } else {
                            cont.resume()
                        }
                    }
                }
            }
        }
    }

    /// 单帧渲染：把图片的 crop 窗口（归一化坐标）铺满画布绘制。
    static func renderFrame(image: CGImage, crop: CGRect, canvas: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(canvas.width), Int(canvas.height),
                                  kCVPixelFormatType_32ARGB, attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: base, width: Int(canvas.width), height: Int(canvas.height),
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
        else { return nil }
        // 归一化 crop → 图片像素坐标窗口 → 该窗口铺满画布（crop 即所画区域）
        let pixelCrop = CGRect(
            x: crop.origin.x * CGFloat(image.width),
            y: crop.origin.y * CGFloat(image.height),
            width: crop.width * CGFloat(image.width),
            height: crop.height * CGFloat(image.height)
        )
        guard let cropped = image.cropping(to: pixelCrop.integral) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(origin: .zero, size: canvas))
        context.draw(cropped, in: CGRect(origin: .zero, size: canvas))
        return buffer
    }
}
