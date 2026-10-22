//
//  KenBurnsSequencerTests.swift
//  IFC CamTests
//
//  回忆六件套 ⑥：幻灯片纯模型（时长/缓动/裁切窗口），视觉流畅度待真机。
//  ① 时长：张数 × 单张；无叠化；frameState 全局时间→格序映射与钳制
//  ② 缓动：easeInOutCubic 端点恒等、中点 0.5、单调不减
//  ③ 裁切窗口：宽高比 = 画布比（等比充满），永不越出图片（归一化 0...1）
//  ④ 运动方向随格序交替且确定（同 index 恒同窗口）
//  ⑤ 写出冒烟：小规格 MP4 落盘可解码（AVAssetWriter 端到端；大画布流畅度待真机）
//

import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import IFC_Cam

@Suite("Ken Burns 幻灯片模型")
struct KenBurnsSequencerTests {

    private let spec = KenBurnsSpec.default
    private let landscape = CGSize(width: 4000, height: 3000)
    private let portrait = CGSize(width: 3000, height: 4000)

    @Test("时长与格序映射：frameState 落在正确张数内，越界时间钳制")
    func durationAndMapping() {
        #expect(KenBurnsSequencer.totalDuration(photoCount: 3) == 9)
        #expect(KenBurnsSequencer.frameState(at: 0, imageSizes: [landscape])?.index == 0)
        #expect(KenBurnsSequencer.frameState(at: 3.1, imageSizes: [landscape, portrait])?.index == 1)
        // 越界钳制到最后一张的末尾窗口
        let clamped = KenBurnsSequencer.frameState(at: 99, imageSizes: [landscape, portrait])
        #expect(clamped?.index == 1)
        #expect(KenBurnsSequencer.frameState(at: -5, imageSizes: [landscape])?.index == 0)
        #expect(KenBurnsSequencer.frameState(at: 0, imageSizes: []) == nil)
    }

    @Test("缓动：端点恒等、中点 0.5、全程单调不减且值域 [0,1]")
    func easing() {
        #expect(KenBurnsSequencer.easeInOutCubic(0) == 0)
        #expect(KenBurnsSequencer.easeInOutCubic(1) == 1)
        #expect(abs(KenBurnsSequencer.easeInOutCubic(0.5) - 0.5) < 1e-9)
        var previous = -1.0
        for i in 0...100 {
            let v = KenBurnsSequencer.easeInOutCubic(Double(i) / 100)
            #expect(v >= 0 && v <= 1)
            #expect(v >= previous)
            previous = v
        }
    }

    @Test("裁切窗口：像素宽高比恒等于画布比，永不越出图片（横图/竖图/方图）")
    func cropWindows() {
        let canvasRatio = spec.canvas.width / spec.canvas.height
        for (name, size) in [("横", landscape), ("竖", portrait), ("方", CGSize(width: 3000, height: 3000))] {
            for index in 0..<6 {
                let motion = KenBurnsSequencer.motion(index: index, imageSize: size)
                for step in 0...20 {
                    let rect = motion.rect(at: motion.startTime + motion.duration * Double(step) / 20)
                    // 归一化窗口换算像素：像素比 = (w·图宽)/(h·图高)，须恒等于画布比
                    let pixelRatio = (rect.width * size.width) / (rect.height * size.height)
                    #expect(abs(pixelRatio - canvasRatio) < 1e-6, "\(name) 格\(index) 步\(step) 比例漂移")
                    #expect(rect.minX >= -1e-9 && rect.minY >= -1e-9, "\(name) 格\(index) 越界")
                    #expect(rect.maxX <= 1 + 1e-9 && rect.maxY <= 1 + 1e-9, "\(name) 格\(index) 越界")
                    #expect(rect.width > 0 && rect.height > 0)
                }
            }
        }
    }

    @Test("运动确定且交替：同 index 恒同窗口；偶数推近（起窗小于终窗），奇数拉远")
    func deterministicAlternating() {
        let first = KenBurnsSequencer.motion(index: 0, imageSize: landscape)
        let again = KenBurnsSequencer.motion(index: 0, imageSize: landscape)
        #expect(first == again)

        let even = KenBurnsSequencer.motion(index: 2, imageSize: landscape)
        #expect(even.start.width < even.end.width)   // 推近后回落 = 起始更“近”
        let odd = KenBurnsSequencer.motion(index: 3, imageSize: landscape)
        #expect(odd.start.width > odd.end.width)
        // 起始≠结束（确有运动）
        #expect(even.start != even.end)
        #expect(odd.start != odd.end)
    }

    @Test("写出冒烟：2 张 0.4s/5fps 小画布 → MP4 落盘且可解码（AVAsset 时长 ≈ 0.8s）")
    func writerSmoke() async throws {
        // 合成两张小图
        func makeImage(_ gray: UInt8) throws -> CGImage {
            var rgba = [UInt8](repeating: gray, count: 8 * 6 * 4)
            enum E: Error { case failed }
            guard let provider = CGDataProvider(data: Data(rgba) as CFData),
                  let image = CGImage(
                    width: 8, height: 6, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { throw E.failed }
            return image
        }
        var spec = KenBurnsSpec(canvas: CGSize(width: 320, height: 180), perPhotoDuration: 0.4, fps: 5)
        spec.zoomOut = 1.1
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kenburns-smoke-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }

        try await SlideshowVideoWriter.write(
            images: [try makeImage(90), try makeImage(160)], to: url, spec: spec)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        #expect(abs(duration.seconds - 0.8) < 0.15)
        #expect(try await asset.load(.tracks).isEmpty == false)
    }
}
