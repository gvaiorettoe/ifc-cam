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
    /// 仅在 sessionQueue 上读写（含照片回调，见 photoOutput(_:didFinishProcessingPhoto:)）。
    nonisolated(unsafe) private var photoContinuation: CheckedContinuation<CapturedPhoto?, Never>?
    private var isConfigured = false

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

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

                guard session.canAddOutput(photoOutput) else {
                    cont.resume(returning: "无法配置照片输出")
                    return
                }
                session.addOutput(photoOutput)
                photoOutput.maxPhotoQualityPrioritization = .quality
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

    // MARK: - 拍照

    /// 拍一张照片（支持 HEIF 的设备上落 HEIF）；返回 nil 表示当前不可拍（未运行/上一张未完成）。
    func capturePhoto() async -> CapturedPhoto? {
        await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard session.isRunning, photoContinuation == nil else {
                    cont.resume(returning: nil)
                    return
                }
                photoContinuation = cont
                let settings = AVCapturePhotoSettings()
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
            let width = (meta[String(kCGImagePropertyPixelWidth)] as? NSNumber)?.int32Value ?? 0
            let height = (meta[String(kCGImagePropertyPixelHeight)] as? NSNumber)?.int32Value ?? 0
            return CapturedPhoto(data: data, orientation: orientation, width: width, height: height)
        }
        // 回到 sessionQueue 再结算 continuation，保证「只在 sessionQueue 上读写」成立。
        sessionQueue.async { [self] in
            photoContinuation?.resume(returning: result)
            photoContinuation = nil
        }
    }
}
