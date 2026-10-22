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
    /// 实况配对视频字节（决策 #2：约 3 秒 mov）；nil = 静态照片。
    var livePhotoMovieData: Data? = nil
}

/// 变焦能力与档位分组（对齐决策 D3：广角/标准/长焦分组胶囊 + 双指连续缩放；
/// 无长焦机型去档但保留数码变焦）。纯数据，分组/夹取逻辑可单测。
struct ZoomCapability: Sendable, Equatable {
    /// 镜头切换点（虚拟多摄设备暴露，如 [0.5, 1, 2, 5]；单摄为 [1]）。
    let switchOverFactors: [Double]
    /// 数码变焦上限（已按产品质量夹取，非硬件无上限值）。
    let maxFactor: Double

    /// 广角档（<1x）。
    var ultrawide: [Double] { switchOverFactors.filter { $0 < 1 } }
    /// 标准档（1x 起、长焦前的原生/裁切焦段，含 2x）。
    var standard: [Double] { switchOverFactors.filter { $0 >= 1 && $0 < 3 } }
    /// 长焦档（≥3x）；空 = 无长焦机型，界面隐藏长焦档。
    var telephoto: [Double] { switchOverFactors.filter { $0 >= 3 } }
    var hasTelephoto: Bool { !telephoto.isEmpty }

    /// 夹取到 [1, maxFactor]（广角机型允许 <1 的下界由调用方按 switchOverFactors 首项处理）。
    func clamp(_ factor: Double) -> Double {
        let lower = switchOverFactors.first ?? 1
        return Swift.min(Swift.max(factor, lower), maxFactor)
    }

    /// 距 factor 最近的切换点（胶囊高亮与吸附显示用）。
    func nearestSwitchOver(to factor: Double) -> Double? {
        switchOverFactors.min(by: { abs($0 - factor) < abs($1 - factor) })
    }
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
    /// 实况拍摄暂存（只在 sessionQueue 上读写）：照片数据与配对 mov 临时地址。
    nonisolated(unsafe) private var pendingPhoto: CapturedPhoto?
    nonisolated(unsafe) private var pendingLiveMovieURL: URL?
    /// 当前相机输入设备（配置时记录，仅 sessionQueue 访问），用于曝光补偿。
    nonisolated(unsafe) private var videoDevice: AVCaptureDevice?
    private var isConfigured = false

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    /// 当前生效的硬件曝光补偿（EV），仅供界面显示；权属裁决见 EVCompensation。
    @Published private(set) var exposureBias: Float = 0
    /// 变焦能力分组与当前倍数（分组胶囊 / 双指缩放 / Camera Control 滑动共用同一状态）。
    @Published private(set) var zoomCapability: ZoomCapability?
    @Published private(set) var zoomFactor: Double = 1
    /// videoZoomFactor KVO：系统控件（Camera Control 滑动）驱动时把倍数同步回界面。
    nonisolated(unsafe) private var zoomObservation: NSKeyValueObservation?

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

                guard let device = Self.bestBackCamera(),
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
                // 实况（决策 #2）：设备支持即打开输出级开关；是否配对由每次拍摄的 settings 决定。
                photoOutput.isLivePhotoCaptureEnabled = photoOutput.isLivePhotoCaptureSupported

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
                // 变焦：发布能力分组；iOS 18+ 挂系统变焦控件（Camera Control 滑动直接驱动 videoZoomFactor）。
                let capability = Self.makeZoomCapability(device: device)
                Task { @MainActor in
                    self.zoomCapability = capability
                    self.zoomFactor = device.videoZoomFactor
                }
                observeZoomFactor(device: device)
                if #available(iOS 18.0, *) {
                    let zoomSlider = AVCaptureSystemZoomSlider(device: device)
                    if session.canAddControl(zoomSlider) {
                        session.addControl(zoomSlider)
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

    // MARK: - 变焦（真实镜头分组 + 数码变焦，决策 D3）

    /// 后置虚拟多摄优先：三摄 → 双摄广角（含超广）→ 双摄 → 单广角。
    /// 虚拟设备暴露镜头切换点，变焦倍数在切换点间平滑过渡（光学），之外为数码裁切。
    private static func bestBackCamera() -> AVCaptureDevice? {
        for deviceType in [AVCaptureDevice.DeviceType.builtInTripleCamera,
                           .builtInDualWideCamera,
                           .builtInDualCamera,
                           .builtInWideAngleCamera] {
            if let device = AVCaptureDevice.default(deviceType, for: .video, position: .back) {
                return device
            }
        }
        return nil
    }

    /// 从设备组装变焦能力：切换点排序去重（含 1x），数码上限夹在 15x 以内。
    nonisolated static func makeZoomCapability(device: AVCaptureDevice) -> ZoomCapability {
        makeZoomCapability(
            switchOvers: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
            hardwareMax: device.activeFormat.videoMaxZoomFactor
        )
    }

    /// 纯逻辑版（测试用）：切换点排序去重、保证含 1x、上限取 min(硬件, 15)。
    nonisolated static func makeZoomCapability(switchOvers: [Double], hardwareMax: CGFloat) -> ZoomCapability {
        var factors = Set(switchOvers.map { ($0 * 100).rounded() / 100 })
        factors.insert(1)
        let sorted = factors.sorted()
        let maxFactor = Swift.min(Double(hardwareMax), 15)
        return ZoomCapability(switchOverFactors: sorted, maxFactor: Swift.max(maxFactor, sorted.last ?? 1))
    }

    /// 设置变焦倍数（夹取到能力范围）；返回实际生效值。无相机硬件时返回 1 且不产生效果。
    @discardableResult
    func setZoom(_ factor: Double) async -> Double {
        await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard let device = videoDevice else {
                    cont.resume(returning: 1)
                    return
                }
                // 能力直接由设备现算，避免跨 actor 读 @Published。
                let clamped = Self.makeZoomCapability(device: device).clamp(factor)
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = clamped
                    device.unlockForConfiguration()
                } catch {
                    Task { @MainActor in self.lastError = "变焦设置失败：\(error.localizedDescription)" }
                    cont.resume(returning: device.videoZoomFactor)
                    return
                }
                Task { @MainActor in self.zoomFactor = clamped }
                cont.resume(returning: clamped)
            }
        }
    }

    /// KVO 同步：Camera Control 滑动 / 系统控件直接改 videoZoomFactor 时回写界面状态。
    private func observeZoomFactor(device: AVCaptureDevice) {
        zoomObservation?.invalidate()
        zoomObservation = device.observe(\.videoZoomFactor, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in
                self?.zoomFactor = value
            }
        }
    }

    // MARK: - 拍照

    /// 拍一张照片（支持 HEIF 的设备上落 HEIF）；返回 nil 表示未运行、连接未就绪或上一张未完成。
    /// livePhoto = true 且设备支持时同步录制约 3 秒配对视频（决策 #2）。
    func capturePhoto(livePhoto: Bool = false) async -> CapturedPhoto? {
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
                pendingPhoto = nil
                pendingLiveMovieURL = nil
                let settings: AVCapturePhotoSettings
                if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.photoQualityPrioritization = .quality
                if livePhoto, photoOutput.isLivePhotoCaptureSupported {
                    let movieURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("ifc-live-\(UUID().uuidString).mov")
                    settings.livePhotoMovieFileURL = movieURL
                    pendingLiveMovieURL = movieURL
                }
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
        // 回到 sessionQueue 暂存，保证「只在 sessionQueue 上读写」成立；
        // 结算推迟到 didFinishCaptureFor（实况配对视频此时才写完）。
        sessionQueue.async { [self] in
            pendingPhoto = result
        }
    }

    /// 一次拍摄全流程收尾：照片 + 实况配对视频都已就绪（或失败），统一结算。
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            print("[CameraController] capture finished with error: \(error)")
        }
        sessionQueue.async { [self] in
            var result = pendingPhoto
            if let movieURL = pendingLiveMovieURL {
                result?.livePhotoMovieData = try? Data(contentsOf: movieURL)
                try? FileManager.default.removeItem(at: movieURL)
            }
            pendingPhoto = nil
            pendingLiveMovieURL = nil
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
