//
//  EVDeviceTests.swift
//  IFC CamTests
//
//  计划 F3 Step 2：真机实拍验证（无相机硬件的环境自动跳过）。
//
//  固定场景连拍 EV −3/0/+3 三张：
//  ① setExposureTargetBias 硬件生效（返回值 + 设备回读 + EXIF ExposureBiasValue）；
//  ② 落盘 photos.render_ev_bias = 0（管线不二次补偿）；
//  ③ 三张亮度均值严格递增（−3 < 0 < +3）。
//
//  前置：设备已解锁、已信任本机、已开开发者模式；首次运行需在手机上允许相机权限，
//  并让摄像头对准一个静止场景（桌面/墙面均可）。
//

import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import IFC_Cam
import UIKit

/// 无相机硬件（模拟器）时整组跳过。
private let hasCameraHardware = AVCaptureDevice.default(
    .builtInWideAngleCamera, for: .video, position: .back) != nil

@Suite("F3 真机实拍验证", .enabled(if: hasCameraHardware, "无相机硬件（模拟器）时跳过"))
struct EVDeviceTests {

    /// 解码 HEIF 并求 64×64 缩略图平均亮度（0…255）。
    private func meanLuminance(_ data: Data) throws -> Double {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
        ]
        let thumb = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
        let w = thumb.width, h = thumb.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = try #require(CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for i in 0..<(w * h) {
            sum += 0.2126 * Double(bytes[i * 4]) + 0.7152 * Double(bytes[i * 4 + 1]) + 0.0722 * Double(bytes[i * 4 + 2])
        }
        return sum / Double(w * h)
    }

    /// 读取 EXIF ExposureBiasValue（硬件测光补偿的落盘证据）。
    private func exifExposureBias(_ data: Data) -> Double? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = props[String(kCGImagePropertyExifDictionary)] as? [String: Any]
        else { return nil }
        return (exif[String(kCGImagePropertyExifExposureBiasValue)] as? NSNumber)?.doubleValue
    }

    @MainActor
    @Test("固定场景 EV −3/0/+3：硬件 bias 生效、落盘 render_ev_bias=0、亮度严格递增")
    func hardwareBiasCapture() async throws {
        let controller = CameraController()
        await controller.configureIfNeeded()
        try #require(controller.lastError == nil,
                     "相机不可用或权限未授予：\(controller.lastError ?? "未知")；请在手机上允许相机权限后重跑")
        controller.start()
        defer { controller.stop() }
        // 会话启动 + 首次 AE 收敛
        try await Task.sleep(for: .seconds(2))

        var means: [Float: Double] = [:]
        var exifBias: [Float: Double] = [:]
        var lastPhoto: CapturedPhoto?
        for ev in [Float(-3), 0, 3] {
            let applied = await controller.setExposureBias(ev)
            #expect(applied == ev, "设备应全额承载 ±3（min…max 通常 ±8），实际夹到 \(applied)")
            // 等自动曝光按新 bias 收敛后再拍
            try await Task.sleep(for: .milliseconds(1500))
            let photo = try #require(await controller.capturePhoto(), "EV \(ev) 拍摄失败")
            means[ev] = try meanLuminance(photo.data)
            exifBias[ev] = exifExposureBias(photo.data)
            print("[F3] EV \(ev): meanLuminance=\(means[ev]!), exifBias=\(exifBias[ev] ?? .nan)")
            lastPhoto = photo
        }

        // ① 硬件 bias 生效证据：EXIF 记录的曝光补偿 ≈ 请求值
        for ev in [Float(-3), 3] {
            let recorded = try #require(exifBias[ev], "EV \(ev) 照片缺 EXIF ExposureBiasValue")
            #expect(abs(recorded - Double(ev)) < 0.51,
                    "EXIF 曝光补偿 \(recorded) 与请求 \(ev) 不符——硬件 bias 未生效")
        }

        // ② 亮度严格递增（±3EV 是 8 倍进光量差，远超静态场景的环境漂移）
        let m3 = try #require(means[-3]), m0 = try #require(means[0]), p3 = try #require(means[3])
        #expect(m3 < m0 && m0 < p3,
                "亮度应随 EV 严格递增：−3→\(m3)，0→\(m0)，+3→\(p3)")

        // ③ 落盘 render_ev_bias = 0（拍摄期硬件承载口径），管线 ev=0 直通不再二次补偿
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-f3-device", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try PhotoStore(directory: dir)
        let resolution = EVCompensation.resolveCapture(requestedEV: 3, hardwareSupported: true)
        let photo = try #require(lastPhoto)
        let record = try store.savePhoto(
            data: photo.data, orientation: photo.orientation,
            width: photo.width, height: photo.height,
            renderEVBias: resolution.renderBias)
        #expect(record.renderEVBias == 0, "硬件承载的照片落盘 render_ev_bias 必须为 0")

        let decoded = FloatImage(width: 1, height: 1, repeating: 0.5)
        #expect(Pipeline.applyEV(decoded, ev: record.renderEVBias) == decoded,
                "render_ev_bias=0 时管线必须直通（无二次压暗/提亮）")
    }
}
