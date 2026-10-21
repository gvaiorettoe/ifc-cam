//
//  CameraController.swift
//  IFC Cam
//
//  计划 F1：AVCaptureSession 最小照片流（HEIF）。
//  会话配置、start/stop 全部在同一条串行 sessionQueue 上执行，互不竞速。
//
//  隔离纪律（Swift 6 兼容）：AVCaptureSession/AVCapturePhotoOutput 不是 Sendable，
//  但其全部访问都限定在串行 sessionQueue 上，故用 nonisolated(unsafe) 显式豁免；
//  @Published 状态留在主 Actor；photoContinuation 只在 sessionQueue 上读写。
//

import AVFoundation
import Combine
import CoreVideo
import ImageIO
import UIKit

/// 一张拍下的照片及其关键元数据。
struct CapturedPhoto: Sendable {
    let data: Data
    let orientation: Int32
    let width: Int32
    let height: Int32
}

@MainActor
final class CameraController: NSObject, ObservableObject {

    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated private let sessionQueue = DispatchQueue(label: "top.ifccam.app.capture")
    /// F2 Step 3：视频帧输出（滤镜预览用），仅在 videoQueue 上回调。
    nonisolated(unsafe) private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated private let videoQueue = DispatchQueue(label: "top.ifccam.app.preview")
    /// 滤镜预览帧回调（BGRA CVPixelBuffer），在 videoQueue 上调用；nil 时帧直接丢弃。
    nonisolated private let videoHandlerLock = NSLock()
    nonisolated(unsafe) private var _videoFrameHandler: ((CVPixelBuffer) -> Void)?
    nonisolated var videoFrameHandler: ((CVPixelBuffer) -> Void)? {
        get {
            videoHandlerLock.lock()
            defer { videoHandlerLock.unlock() }
            return _videoFrameHandler
        }
        set {
            videoHandlerLock.lock()
            _videoFrameHandler = newValue
            videoHandlerLock.unlock()
        }
    }
    /// 仅在 sessionQueue 上读写（含照片回调，见 photoOutput(_:didFinishProcessingPhoto:)）。
    nonisolated(unsafe) private var photoContinuation: CheckedContinuation<CapturedPhoto?, Never>?
    /// 当前相机输入设备（配置时记录，仅 sessionQueue 访问），用于曝光补偿。
    nonisolated(unsafe) private var videoDevice: AVCaptureDevice?
    private var isConfigured = false

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    /// 当前生效的硬件曝光补偿（EV），仅供界面显示；权属裁决见 EVCompensation。
    @Published private(set) var exposureBias: Float = 0

    // MARK: - 配置（一次性）

    func configureIfNeeded() async {
        guard !isConfigured else { return }
        guard await Self.requestAccess() else {
            lastError = "相机权限被拒绝，请在系统设置中允许使用相机。"
            return
        }
        let errorMessage: String? = await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                session.beginConfiguration()
                defer { session.commitConfiguration() }
                session.sessionPreset = .photo

                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(input) else {
                    cont.resume(returning: "无法配置相机输入")
                    return
                }
                session.addInput(input)
                videoDevice = device

                guard session.canAddOutput(photoOutput) else {
                    cont.resume(returning: "无法配置照片输出")
                    return
                }
                session.addOutput(photoOutput)
                photoOutput.maxPhotoQualityPrioritization = .quality

                // F2 Step 3：视频帧输出（滤镜预览帧率实测）。BGRA 原值，迟到帧直接丢弃。
                videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
                guard session.canAddOutput(videoOutput) else {
                    cont.resume(returning: "无法配置视频帧输出")
                    return
                }
                session.addOutput(videoOutput)
                // 预览测量目标钉在 30fps（设备格式支持时）
                if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) {
                    do {
                        try device.lockForConfiguration()
                        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                        device.unlockForConfiguration()
                    } catch {
                        // 保持设备默认帧率；不能在未持有配置锁时写入设备属性。
                        print("[CameraController] preview frame rate unchanged: \(error)")
                    }
                }
                cont.resume(returning: nil)
            }
        }
        if let errorMessage {
            lastError = errorMessage
        } else {
            isConfigured = true
        }
    }

    // MARK: - 会话控制

    func start() {
        sessionQueue.async { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.session.startRunning()
            Task { @MainActor in self.isRunning = true }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            Task { @MainActor in self.isRunning = false }
        }
    }

    // MARK: - 曝光补偿（计划 F3：拍摄期硬件承载）

    /// 拍摄界面 EV −3…+3 → 硬件 setExposureTargetBias 改变传感器进光量。
    /// 落盘侧配合：以此路径补偿的照片 savePhoto(renderEVBias: 0)，管线不二次乘算。
    /// 返回实际生效的 bias（经 UI ±3 与设备范围夹取）；无相机硬件时返回 0 且不产生效果。
    /// 真机实测（iPhone 17 Pro / iOS 27）：setExposureTargetBias 必须先 lockForConfiguration，
    /// 否则抛 NSGenericException 直接闪退——模拟器无法暴露此约束。
    @discardableResult
    func setExposureBias(_ ev: Float) async -> Float {
        await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard let device = videoDevice else {
                    cont.resume(returning: 0)
                    return
                }
                let resolution = EVCompensation.resolveCapture(
                    requestedEV: ev,
                    hardwareSupported: true,
                    deviceRange: device.minExposureTargetBias...device.maxExposureTargetBias
                )
                do {
                    try device.lockForConfiguration()
                    device.setExposureTargetBias(resolution.captureBias)
                    device.unlockForConfiguration()
                } catch {
                    Task { @MainActor in self.lastError = "曝光补偿设置失败：\(error.localizedDescription)" }
                    cont.resume(returning: 0)
                    return
                }
                Task { @MainActor in self.exposureBias = resolution.captureBias }
                cont.resume(returning: resolution.captureBias)
            }
        }
    }

    // MARK: - 拍照

    /// 拍一张照片（支持 HEIF 的设备上落 HEIF）；返回 nil 表示未运行、连接未就绪或上一张未完成。
    func capturePhoto() async -> CapturedPhoto? {
        await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard session.isRunning,
                      photoContinuation == nil,
                      let connection = photoOutput.connection(with: .video),
                      connection.isActive,
                      connection.isEnabled else {
                    cont.resume(returning: nil)
                    return
                }
                photoContinuation = cont
                let settings: AVCapturePhotoSettings
                if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.photoQualityPrioritization = .quality
                photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    // MARK: - 权限

    private static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let result: CapturedPhoto? = photo.fileDataRepresentation().map { data in
            let meta = photo.metadata
            let orientation = (meta[String(kCGImagePropertyOrientation)] as? NSNumber)?.int32Value ?? 1
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
            let width = (properties?[String(kCGImagePropertyPixelWidth)] as? NSNumber)?.int32Value ?? 0
            let height = (properties?[String(kCGImagePropertyPixelHeight)] as? NSNumber)?.int32Value ?? 0
            return CapturedPhoto(data: data, orientation: orientation, width: width, height: height)
        }
        if let error {
            // 真机排查用：拍摄在 AVFoundation 层失败时留下原因（会话中断/资源冲突等）。
            print("[CameraController] capture error: \(error)")
        }
        // 回到 sessionQueue 再结算 continuation，保证「只在 sessionQueue 上读写」成立。
        sessionQueue.async { [self] in
            photoContinuation?.resume(returning: result)
            photoContinuation = nil
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate（F2 Step 3 滤镜预览）

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let handler = videoFrameHandler,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        handler(pixelBuffer)
    }
}
