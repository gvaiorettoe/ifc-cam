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
import CoreMotion
import CoreVideo
import ImageIO
import UIKit

enum CaptureRotation {
    static func angle(device: UIDeviceOrientation, interface: UIInterfaceOrientation) -> CGFloat {
        switch device {
        case .portrait: return 90
        case .portraitUpsideDown: return 270
        case .landscapeLeft: return 0
        case .landscapeRight: return 180
        default:
            switch interface {
            case .portrait: return 90
            case .portraitUpsideDown: return 270
            case .landscapeLeft: return 180
            case .landscapeRight: return 0
            default: return 90
            }
        }
    }
}

/// 一张拍下的照片及其关键元数据。
struct CapturedPhoto: Sendable {
    let data: Data
    let orientation: Int32
    let width: Int32
    let height: Int32
    /// 实况配对视频字节（决策 #2：约 3 秒 mov）；nil = 静态照片。
    var livePhotoMovieData: Data? = nil
}

/// 闪光灯档位：拍摄页按「自动 → 开 → 关」循环，快门时写入 AVCapturePhotoSettings。
/// 写入前必须经 photoOutput.supportedFlashModes 校验——不受支持的 flashMode 会让
/// capturePhoto 抛 Objective-C 异常；不支持时（如无闪光灯的前摄）保持系统默认 .off。
/// 「仅在设备支持时采用所请求档位」的做法同 Book-Viewer PR #7：
/// https://github.com/Al2800/Book-Viewer/pull/7
nonisolated enum CameraFlashMode: String, CaseIterable, Sendable {
    case auto, on, off

    /// 点按闪光灯按钮后的下一档。
    var next: CameraFlashMode {
        switch self {
        case .auto: .on
        case .on: .off
        case .off: .auto
        }
    }

    var symbolName: String {
        switch self {
        case .auto: "bolt.badge.automatic"
        case .on: "bolt.fill"
        case .off: "bolt.slash"
        }
    }

    var captureMode: AVCaptureDevice.FlashMode {
        switch self {
        case .auto: .auto
        case .on: .on
        case .off: .off
        }
    }

    /// 本次快门应写入 settings.flashMode 的值；当前镜头不支持所选档位时返回 nil（不写入）。
    static func photoFlashMode(for mode: CameraFlashMode,
                               supported: [AVCaptureDevice.FlashMode]) -> AVCaptureDevice.FlashMode? {
        supported.contains(mode.captureMode) ? mode.captureMode : nil
    }
}

/// 变焦锚点分组（决策 D3/#18：广角/标准/长焦三段胶囊；锚点含数码扩展档，如长焦 8x）。
struct ZoomGroup: Sendable, Equatable, Identifiable {
    /// "wide" / "standard" / "tele"。
    let id: String
    /// 组内焦段倍数，升序。
    let anchors: [Double]
}

/// 变焦能力与档位分组（对齐 Web camera-zoom.js：分组胶囊点按循环 + 双指捏合 ±4% 吸附；
/// 无长焦机型去长焦档但保留数码变焦）。纯数据，分组/夹取/吸附逻辑可单测。
///
/// 坐标约定（2026-10-26，Expo expo-camera PR #45409 同款修正）：全部倍数均按
/// 「主摄 1× 等效」归一化——虚拟多摄同时含超广角+广角构成（三摄/双摄广角）时，
/// videoZoomFactor 1.0 对应超广角镜头，系统相机「1×」位于首个镜头切换点
/// （iPhone 15 Pro 起典型为 2.0）。设备边界换算：deviceFactor = 归一化倍数 × mainFactor。
struct ZoomCapability: Sendable, Equatable {
    /// 镜头切换点（归一化，如 [0.5, 1, 2, 4]；单摄为 [1]）。
    let switchOverFactors: [Double]
    /// 数码变焦上限（归一化；已按产品质量夹取：有长焦 8x / 无长焦 4x，对齐 Web maxDigitalZoom）。
    let maxFactor: Double
    /// 胶囊分组（空组不出现；长焦组在上限允许时追加 8x 数码锚点）。
    let groups: [ZoomGroup]
    /// 主摄 1× 等效对应的硬件 videoZoomFactor（虚拟多摄可能 ≠ 1；归一化基准）。
    let mainFactor: Double

    /// 吸附容差（Web SNAP_RATIO：相对偏差 ±4%）。
    static let snapRatio = 0.04

    /// 全部吸附锚点（分组顺序 = 广角 → 标准 → 长焦，组内升序）。
    var allAnchors: [Double] { groups.flatMap(\.anchors) }
    var hasTelephoto: Bool { groups.contains { $0.id == "tele" } }

    /// 夹取到 [首切换点, maxFactor]。
    func clamp(_ factor: Double) -> Double {
        let lower = switchOverFactors.first ?? 1
        return Swift.min(Swift.max(factor, lower), maxFactor)
    }

    /// 距 factor 最近的锚点（Web 语义：按相对距离 |a−z|/a 比较）。
    func nearestAnchor(to factor: Double) -> Double? {
        allAnchors.min(by: { abs($0 - factor) / $0 < abs($1 - factor) / $1 })
    }

    /// 吸附判定：最近锚点相对偏差 ≤ ±4% 时返回该锚点，否则 nil。
    func snappedAnchor(for factor: Double) -> Double? {
        guard let near = nearestAnchor(to: factor),
              abs(near - factor) / near <= Self.snapRatio else { return nil }
        return near
    }

    /// 胶囊点按目标（Web camera-zoom.js 点击规则）：
    /// 组未激活 → 组内首焦段；组已激活且多焦段 → 循环到组内下一焦段。
    func nextInGroup(groupID: String, currentZoom: Double) -> Double? {
        guard let group = groups.first(where: { $0.id == groupID }),
              let first = group.anchors.first else { return nil }
        let isActive = snappedAnchor(for: currentZoom).map { group.anchors.contains($0) } == true
        guard isActive, group.anchors.count > 1,
              let index = group.anchors.firstIndex(where: { abs($0 - currentZoom) / $0 <= Self.snapRatio })
        else { return first }
        return group.anchors[(index + 1) % group.anchors.count]
    }

    /// 标称焦段 mm（胶囊与读数显示）：已知倍数取标称值，其余按 24mm 等效换算（Web eqMm）。
    static func focalMM(for factor: Double) -> Int {
        switch (factor * 100).rounded() / 100 {
        case 0.5: return 13
        case 1: return 24
        case 2: return 48
        case 3: return 77
        case 4: return 100
        case 5: return 120
        case 8: return 200
        default: return Int((24 * factor).rounded())
        }
    }
}

@MainActor
final class CameraController: NSObject, ObservableObject {

    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated private let sessionQueue = DispatchQueue(label: "top.ifccam.app.capture")
    nonisolated(unsafe) private var sessionObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var wantsRunning = false
    /// F2 Step 3：视频帧输出（滤镜预览用），仅在 videoQueue 上回调。
    nonisolated(unsafe) private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated private let videoQueue = DispatchQueue(label: "top.ifccam.app.preview")
    /// 滤镜预览帧回调（BGRA CVPixelBuffer），在 videoQueue 上调用；
    /// handler 为 nil 时帧仍暂存到 latestPreviewFrame（胶片模拟试片抓帧用）。
    nonisolated private let videoHandlerLock = NSLock()
    nonisolated(unsafe) private var _videoFrameHandler: ((CVPixelBuffer) -> Void)?
    /// 最近一帧预览像素（BGRA），始终暂存；仅经 videoHandlerLock 读写。
    nonisolated(unsafe) private var _latestPreviewFrame: CVPixelBuffer?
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

    /// 最近一帧预览（试片缩略图用）；无相机硬件或会话未运行时返回 nil。
    nonisolated func latestPreviewFrame() -> CVPixelBuffer? {
        videoHandlerLock.lock()
        defer { videoHandlerLock.unlock() }
        return _latestPreviewFrame
    }
    /// 仅在 sessionQueue 上读写（含照片回调，见 photoOutput(_:didFinishProcessingPhoto:)）。
    nonisolated(unsafe) private var photoContinuation: CheckedContinuation<CapturedPhoto?, Never>?
    /// 实况拍摄暂存（只在 sessionQueue 上读写）：照片数据与配对 mov 临时地址。
    nonisolated(unsafe) private var pendingPhoto: CapturedPhoto?
    nonisolated(unsafe) private var pendingLiveMovieURL: URL?
    nonisolated(unsafe) private var livePhotoRequested = false
    nonisolated(unsafe) private var captureStartedAt: Date?
    /// 当前相机输入设备与输入（仅 sessionQueue 访问），用于曝光补偿和前后摄切换。
    nonisolated(unsafe) private var videoDevice: AVCaptureDevice?
    nonisolated(unsafe) private var videoInput: AVCaptureDeviceInput?
    private var isConfigured = false

    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?
    /// 当前生效的硬件曝光补偿（EV），仅供界面显示；权属裁决见 EVCompensation。
    @Published private(set) var exposureBias: Float = 0
    /// 变焦能力分组与当前倍数（分组胶囊 / 双指缩放 / Camera Control 滑动共用同一状态）。
    @Published private(set) var zoomCapability: ZoomCapability?
    @Published private(set) var zoomFactor: Double = 1
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var canSwitchCamera = false
    @Published private(set) var isSwitchingCamera = false
    var hapticsEnabled = true
    /// 自定义 Camera Control 仅在 sessionQueue 上读写；AnyObject 避免向低系统版本暴露新类型。
    nonisolated(unsafe) private var cameraZoomControl: AnyObject?
    nonisolated(unsafe) private var cameraPositionControl: AnyObject?
    /// Camera Control 全屏时隐藏应用内重复的焦段与镜头浮层。
    @Published private(set) var isSystemControlPresented = false
    /// videoZoomFactor KVO：系统控件（Camera Control 滑动）驱动时把倍数同步回界面。
    nonisolated(unsafe) private var zoomObservation: NSKeyValueObservation?

    override init() {
        super.init()
        // Apple's AVCam recovery pattern: observe interruption and media-services reset.
        // https://github.com/AppTyrant/AVCamBuildingACameraApp
        let center = NotificationCenter.default
        sessionObservers = [
            center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] _ in
                self?.sessionQueue.async { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        self.isRunning = false
                        self.lastError = String(localized: "camera.interrupted")
                    }
                }
            },
            center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in
                self?.resumeAfterInterruption()
            },
            center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
                self?.sessionQueue.async { [weak self] in
                    guard let self else { return }
                    let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                    if error?.code == .mediaServicesWereReset, self.wantsRunning {
                        self.resumeOnSessionQueue()
                    } else {
                        Task { @MainActor in self.lastError = String(localized: "camera.sessionError") }
                    }
                }
            }
        ]
    }

    deinit {
        for observer in sessionObservers { NotificationCenter.default.removeObserver(observer) }
    }

    nonisolated private func resumeAfterInterruption() {
        sessionQueue.async { [weak self] in
            guard let self, self.wantsRunning else { return }
            self.resumeOnSessionQueue()
        }
    }

    nonisolated private func resumeOnSessionQueue() {
        if !session.isRunning { session.startRunning() }
        let running = session.isRunning
        Task { @MainActor in
            self.isRunning = running
            self.lastError = running ? nil : String(localized: "camera.unavailable")
        }
    }

    // MARK: - 握持方向（W10 竖横混拍：运动传感器优先，见 CaptureOrientation）

    /// 运动传感器：只订阅加速度计（最省电），15Hz 足够方向推断；仅在会话运行期间订阅。
    private let motionManager = CMMotionManager()
    private let motionQueue = OperationQueue()
    /// 最近重力向量、最后已知物理方向与「是否收到过样本」；仅经 gravityLock 读写
    /// （运动回调队列与快门路径可能并访，非主 Actor 共享状态）。
    nonisolated(unsafe) private var latestGravity: (x: Double, y: Double, z: Double)?
    nonisolated(unsafe) private var lastKnownDeviceOrientation: UIDeviceOrientation = .portrait
    nonisolated(unsafe) private var hasMotionSample = false
    private let gravityLock = NSLock()

    // MARK: - 配置（一次性）

    func setLivePhotoCaptureEnabled(_ enabled: Bool) {
        sessionQueue.async { [self] in
            livePhotoRequested = enabled
            // Before the output is attached, support is not yet known. Configure it
            // after all outputs have been added; only reconfigure an active session.
            guard session.outputs.contains(photoOutput) else { return }
            let shouldEnable = enabled && photoOutput.isLivePhotoCaptureSupported
            if photoOutput.isLivePhotoCaptureEnabled != shouldEnable {
                photoOutput.isLivePhotoCaptureEnabled = shouldEnable
            }
        }
    }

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
                videoInput = input

                guard session.canAddOutput(photoOutput) else {
                    cont.resume(returning: "无法配置照片输出")
                    return
                }
                session.addOutput(photoOutput)
                photoOutput.maxPhotoQualityPrioritization = .balanced
                // F2 Step 3：视频帧输出（滤镜预览帧率实测）。BGRA 原值，迟到帧直接丢弃。
                videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                videoOutput.alwaysDiscardsLateVideoFrames = true
                videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
                guard session.canAddOutput(videoOutput) else {
                    cont.resume(returning: "无法配置视频帧输出")
                    return
                }
                session.addOutput(videoOutput)
                // Inspect support only after the final session topology is in place.
                // https://developer.apple.com/documentation/avfoundation/avcapturephotooutput
                photoOutput.isLivePhotoCaptureEnabled = livePhotoRequested && photoOutput.isLivePhotoCaptureSupported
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
                // 每次进入拍摄从主摄 1× 等效开始（虚拟多摄设备该值 = mainFactor ≠ 1，
                // Expo expo-camera PR #45409）；避免沿用上次硬件焦段。
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = capability.mainFactor
                    device.unlockForConfiguration()
                } catch {
                    print("[CameraController] initial zoom unchanged: \(error)")
                }
                #if DEBUG
                print("[CameraController] zoom diag: constituents=\(device.constituentDevices.map(\.deviceType.rawValue)) switchOver=\(device.virtualDeviceSwitchOverVideoZoomFactors) min=\(device.minAvailableVideoZoomFactor) main=\(capability.mainFactor) setTo=\(device.videoZoomFactor)")
                #endif
                let position = device.position
                let canSwitch = Self.bestCamera(for: .front) != nil
                Task { @MainActor in
                    self.zoomCapability = capability
                    self.zoomFactor = 1
                    self.cameraPosition = position
                    self.canSwitchCamera = canSwitch
                }
                observeZoomFactor(device: device)
                configureCaptureControls(for: device)
                cont.resume(returning: nil)
            }
        }
        if let errorMessage {
            lastError = errorMessage
        } else {
            isConfigured = true
        }
    }

    /// Camera Control 的变焦仅覆盖真实焦段；前后摄由有图标和文字的独立 picker 明确选择。
    /// Apple 的公开 AVCaptureSlider 只能给整条控件一个 symbol，不能给末端档位单独加前摄图标。
    /// https://developer.apple.com/documentation/avfoundation/enhancing-your-app-experience-with-the-camera-control
    /// Apple 开源示例中的切换控件图标：https://github.com/apple/ml-fastvlm/blob/main/app/Video/CameraControlsView.swift
    nonisolated private func configureCaptureControls(for device: AVCaptureDevice) {
        guard #available(iOS 18.0, *) else { return }
        for control in session.controls {
            session.removeControl(control)
        }
        cameraZoomControl = nil
        cameraPositionControl = nil
        guard session.supportsControls else { return }
        session.setControlsDelegate(self, queue: sessionQueue)

        let capability = Self.makeZoomCapability(device: device)
        if capability.mainFactor != 1 {
            let slider = AVCaptureSlider(
                String(localized: "camera.zoom"),
                symbolName: "plusminus.magnifyingglass",
                in: Float(capability.switchOverFactors.first ?? 1)...Float(capability.maxFactor)
            )
            slider.localizedValueFormat = "%@×"
            slider.prominentValues = capability.allAnchors.map { Float($0) }
            slider.value = Float(capability.clamp(Double(device.videoZoomFactor) / capability.mainFactor))
            slider.setActionQueue(sessionQueue) { [weak self, weak slider] value in
                guard let self, let slider,
                      self.videoDevice === device, self.cameraZoomControl === slider else { return }
                self.applyCameraControlZoom(value, device: device, capability: capability)
            }
            if session.canAddControl(slider) {
                cameraZoomControl = slider
                session.addControl(slider)
            }
        } else {
            let zoomSlider = AVCaptureSystemZoomSlider(device: device)
            if session.canAddControl(zoomSlider) {
                session.addControl(zoomSlider)
            }
        }
        guard Self.bestCamera(for: device.position == .back ? .front : .back) != nil else { return }
        let picker = AVCaptureIndexPicker(
            String(localized: "camera.switchPosition"),
            symbolName: "arrow.triangle.2.circlepath.camera.fill",
            localizedIndexTitles: [String(localized: "camera.back"), String(localized: "camera.front")]
        )
        picker.selectedIndex = device.position == .front ? 1 : 0
        picker.setActionQueue(sessionQueue) { [weak self, weak picker] selectedIndex in
            guard let self, let picker,
                  self.videoDevice === device, self.cameraPositionControl === picker else { return }
            let currentIndex = device.position == .front ? 1 : 0
            guard selectedIndex != currentIndex else { return }
            picker.isEnabled = false
            Task { @MainActor [weak self, weak picker] in
                guard let self else { return }
                let switched = await self.switchCamera()
                self.sessionQueue.async { [weak self, weak picker] in
                    guard let self, let picker, self.cameraPositionControl === picker else { return }
                    picker.isEnabled = true
                    if !switched { picker.selectedIndex = currentIndex }
                }
            }
        }
        if session.canAddControl(picker) {
            cameraPositionControl = picker
            session.addControl(picker)
        }
    }

    // MARK: - 会话控制

    func start() {
        // 配置失败（无硬件、权限拒绝或输入/输出装配失败）时不能启动空会话；
        // 避免无效 startRunning 触发运行时错误，并干扰拍摄页退出后的导航转场。
        guard isConfigured else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        startMotionUpdates()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = true
            guard !self.session.isRunning else { return }
            self.session.startRunning()
            // 会话启动可能重置虚拟多摄的 videoZoomFactor（Expo PR #45409：默认落回
            // 超广角 1.0），启动后重新钉回主摄 1× 等效。
            if let device = self.videoDevice {
                let capability = Self.makeZoomCapability(device: device)
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = capability.mainFactor
                    device.unlockForConfiguration()
                } catch {
                    print("[CameraController] start zoom reset failed: \(error)")
                }
            }
            Task { @MainActor in self.isRunning = true }
        }
    }

    func stop() {
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        stopMotionUpdates()
        isSystemControlPresented = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = false
            guard self.session.isRunning else { return }
            self.session.stopRunning()
            Task { @MainActor in self.isRunning = false }
        }
    }

    // MARK: - 运动传感器（拍摄方向，W10）

    /// 会话运行期间以 15Hz 订阅加速度计：每次样本更新重力向量，方向明确时顺带
    /// 更新「最后已知物理方向」。无硬件（模拟器）时静默跳过，快门路径回落旧逻辑。
    private func startMotionUpdates() {
        guard motionManager.isAccelerometerAvailable, !motionManager.isAccelerometerActive else { return }
        motionManager.accelerometerUpdateInterval = 1.0 / 15.0
        motionManager.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let data else { return }
            let a = data.acceleration
            self.gravityLock.lock()
            self.latestGravity = (a.x, a.y, a.z)
            self.hasMotionSample = true
            if let orientation = CaptureOrientation.deviceOrientation(
                gravityX: a.x, gravityY: a.y, gravityZ: a.z) {
                self.lastKnownDeviceOrientation = orientation
            }
            self.gravityLock.unlock()
        }
    }

    private func stopMotionUpdates() {
        if motionManager.isAccelerometerActive {
            motionManager.stopAccelerometerUpdates()
        }
    }

    /// 快门时刻的物理握持方向。优先级：最新重力向量 → 最后已知物理方向 →
    /// UIDevice（未知/平放时由 CaptureRotation.angle 回落界面方向）。
    /// 从未收到过运动样本（模拟器/无硬件）时保持既有 UIDevice/界面回落行为不变。
    private func physicalOrientation() -> UIDeviceOrientation {
        gravityLock.lock()
        let gravity = latestGravity
        let lastKnown = lastKnownDeviceOrientation
        let hasSample = hasMotionSample
        gravityLock.unlock()
        if let gravity,
           let derived = CaptureOrientation.deviceOrientation(
               gravityX: gravity.x, gravityY: gravity.y, gravityZ: gravity.z) {
            return derived
        }
        guard hasSample else { return UIDevice.current.orientation }
        if lastKnown != .unknown, lastKnown != .faceUp, lastKnown != .faceDown {
            return lastKnown
        }
        return UIDevice.current.orientation
    }

    // MARK: - 曝光补偿（计划 F3：拍摄期硬件承载）

    /// 拍摄界面 EV −3…+3 → 硬件 setExposureTargetBias 改变传感器进光量。
    /// 落盘侧配合：以此路径补偿的照片 savePhoto(renderEVBias: 0)，管线不二次乘算。
    /// 返回实际生效的 bias（经 UI ±3 与设备范围夹取）；无相机硬件时返回 0 且不产生效果。
    /// 真机实测（iPhone 17 Pro / iOS 27）：setExposureTargetBias 必须先 lockForConfiguration，
    /// 否则抛 NSGenericException 直接闪退——模拟器无法暴露此约束。
    @discardableResult
    func setExposureBias(_ ev: Float) async -> Float {
        return await withCheckedContinuation { cont in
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

    /// 前后摄在同一串行会话中切换；拍摄中或新输入不可用时保持原镜头。
    @discardableResult
    func switchCamera() async -> Bool {
        guard canSwitchCamera, !isSwitchingCamera else { return false }
        isSwitchingCamera = true
        defer { isSwitchingCamera = false }
        return await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard let oldInput = videoInput,
                      let oldDevice = videoDevice,
                      photoContinuation == nil else {
                    cont.resume(returning: false)
                    return
                }
                let targetPosition: AVCaptureDevice.Position = oldDevice.position == .back ? .front : .back
                guard let device = Self.bestCamera(for: targetPosition),
                      let input = try? AVCaptureDeviceInput(device: device) else {
                    cont.resume(returning: false)
                    return
                }

                session.beginConfiguration()
                defer { session.commitConfiguration() }
                session.removeInput(oldInput)
                guard session.canAddInput(input) else {
                    session.addInput(oldInput)
                    configureCaptureControls(for: oldDevice)
                    cont.resume(returning: false)
                    return
                }
                session.addInput(input)
                videoInput = input
                videoDevice = device

                let capability = Self.makeZoomCapability(device: device)
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = capability.mainFactor
                    device.setExposureTargetBias(0)
                    device.unlockForConfiguration()
                } catch {
                    Task { @MainActor in self.lastError = "切换后变焦设置失败：\(error.localizedDescription)" }
                }
                configureCaptureControls(for: device)
                observeZoomFactor(device: device)
                let position = device.position
                let canSwitch = Self.bestCamera(for: oldDevice.position) != nil
                Task { @MainActor in
                    self.cameraPosition = position
                    self.zoomCapability = capability
                    self.zoomFactor = 1
                    self.exposureBias = 0
                    self.canSwitchCamera = canSwitch
                    IFCHaptics.selection(enabled: self.hapticsEnabled)
                }
                cont.resume(returning: true)
            }
        }
    }

    nonisolated private static func bestCamera(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        switch position {
        case .front:
            for deviceType in [AVCaptureDevice.DeviceType.builtInWideAngleCamera,
                               .builtInTrueDepthCamera] {
                if let device = AVCaptureDevice.default(deviceType, for: .video, position: .front) {
                    return device
                }
            }
            return nil
        case .back:
            return bestBackCamera()
        default:
            return nil
        }
    }

    /// 后置虚拟多摄优先：三摄 → 双摄广角（含超广）→ 双摄 → 单广角。
    /// 虚拟设备暴露镜头切换点，变焦倍数在切换点间平滑过渡（光学），之外为数码裁切。
    nonisolated private static func bestBackCamera() -> AVCaptureDevice? {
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

    /// 从设备组装变焦能力（全部归一化到主摄 1× 等效坐标）。
    /// 主摄判定（Expo expo-camera PR #45409 同款修正）：虚拟多摄同时含超广角+广角
    /// 构成（三摄/双摄广角）时 videoZoomFactor 1.0 对应超广角，系统相机「1×」位于
    /// 首个镜头切换点（iPhone 15 Pro 起典型 2.0）；其余设备 1.0 即主摄。
    nonisolated static func makeZoomCapability(device: AVCaptureDevice) -> ZoomCapability {
        var factors = device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
        let minZoom = Double(device.minAvailableVideoZoomFactor)
        let constituents = device.constituentDevices
        let hasUltraWide = constituents.contains { $0.deviceType == .builtInUltraWideCamera }
        let hasWide = constituents.contains { $0.deviceType == .builtInWideAngleCamera }
        let mainFactor = (hasUltraWide && hasWide) ? (factors.first ?? 1) : 1
        // 超广角档 = 设备最小可用倍数（老机型 0.5；主摄≠1 的新语义机型为 1.0）
        if minZoom > 0, minZoom < mainFactor, !factors.contains(where: { abs($0 - minZoom) < 0.005 }) {
            factors.append(minZoom)
        }
        return makeZoomCapability(
            switchOvers: factors,
            hardwareMax: device.activeFormat.videoMaxZoomFactor,
            mainFactor: mainFactor
        )
    }

    /// 纯逻辑版（测试用）：先按 mainFactor 归一化再排序去重、保证含 1x；
    /// 数码上限对齐 Web DEVICE_PROFILES——有长焦机型 8x（200mm 端）、无长焦机型 4x，
    /// 上限不低于最高镜头切换点（地板规则）；分组 = 广角(<1) / 标准(1..<3) / 长焦(≥3)，
    /// 长焦组在上限达到 8x 时追加 8x 数码锚点（Web pro 配置的 200mm 档）。
    nonisolated static func makeZoomCapability(switchOvers: [Double], hardwareMax: CGFloat,
                                               mainFactor: Double = 1) -> ZoomCapability {
        let base = Swift.max(mainFactor, 0.001)
        var factors = Set(switchOvers.map { (($0 / base) * 100).rounded() / 100 })
        factors.insert(1)
        let sorted = factors.sorted()
        let hasTelephoto = sorted.contains { $0 >= 3 }
        let cap = Swift.min(Double(hardwareMax) / base, hasTelephoto ? 8 : 4)
        let maxFactor = Swift.max(cap, sorted.last ?? 1)

        var groups: [ZoomGroup] = []
        let wide = sorted.filter { $0 < 1 }
        if !wide.isEmpty { groups.append(ZoomGroup(id: "wide", anchors: wide)) }
        let standard = sorted.filter { $0 >= 1 && $0 < 3 }
        if !standard.isEmpty { groups.append(ZoomGroup(id: "standard", anchors: standard)) }
        var telephoto = sorted.filter { $0 >= 3 }
        if !telephoto.isEmpty, maxFactor >= 8, !telephoto.contains(8) { telephoto.append(8) }
        if !telephoto.isEmpty { groups.append(ZoomGroup(id: "tele", anchors: telephoto)) }
        return ZoomCapability(switchOverFactors: sorted, maxFactor: maxFactor,
                              groups: groups, mainFactor: mainFactor)
    }

    /// 设置变焦倍数（归一化坐标，夹取到能力范围）；返回实际生效值。
    /// 设备边界：deviceFactor = 归一化倍数 × mainFactor。无相机硬件时返回 1 且不产生效果。
    @discardableResult
    func setZoom(_ factor: Double) async -> Double {
        await withCheckedContinuation { cont in
            sessionQueue.async { [self] in
                guard let device = videoDevice else {
                    cont.resume(returning: 1)
                    return
                }
                // 能力直接由设备现算，避免跨 actor 读 @Published。
                let capability = Self.makeZoomCapability(device: device)
                let clamped = capability.clamp(factor)
                do {
                    try device.lockForConfiguration()
                    device.videoZoomFactor = clamped * capability.mainFactor
                    device.unlockForConfiguration()
                } catch {
                    Task { @MainActor in self.lastError = "变焦设置失败：\(error.localizedDescription)" }
                    cont.resume(returning: clamped)
                    return
                }
                Task { @MainActor in self.zoomFactor = clamped }
                cont.resume(returning: clamped)
            }
        }
    }

    /// 自定义滑杆回调已在 sessionQueue；按主摄等效坐标转换后更新真实镜头。
    nonisolated private func applyCameraControlZoom(
        _ value: Float, device: AVCaptureDevice, capability: ZoomCapability
    ) {
        let target = capability.clamp(Double(value)) * capability.mainFactor
        guard abs(Double(device.videoZoomFactor) - target) > 0.0001 else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = target
            device.unlockForConfiguration()
        } catch {
            Task { @MainActor in self.lastError = "变焦设置失败：\(error.localizedDescription)" }
        }
    }

    /// KVO 同步：Camera Control 滑动 / 系统控件直接改 videoZoomFactor 时回写界面状态
    /// （设备倍数 ÷ mainFactor 归一化）。
    nonisolated private func observeZoomFactor(device: AVCaptureDevice) {
        zoomObservation?.invalidate()
        zoomObservation = device.observe(\.videoZoomFactor, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in
                guard let self, let capability = self.zoomCapability else { return }
                self.zoomFactor = value / capability.mainFactor
            }
            self?.sessionQueue.async { [weak self] in
                guard let self, self.videoDevice === device else { return }
                if #available(iOS 18.0, *), let slider = self.cameraZoomControl as? AVCaptureSlider {
                    let zoom = Float(Double(value) / Self.makeZoomCapability(device: device).mainFactor)
                    if abs(slider.value - zoom) > 0.0001 {
                        slider.value = zoom
                    }
                }
            }
        }
    }

    // MARK: - 拍照

    /// 拍一张照片（支持 HEIF 的设备上落 HEIF）；返回 nil 表示未运行、连接未就绪或上一张未完成。
    /// livePhoto = true 且设备支持时同步录制约 3 秒配对视频（决策 #2）。
    /// flashMode 为拍摄页闪光灯档位；当前镜头不支持该档位时不闪光。
    func capturePhoto(livePhoto: Bool = false, flashMode: CameraFlashMode = .off) async -> CapturedPhoto? {
        // 界面可能锁在竖屏，照片仍应跟随手机实际握持方向（重力向量优先，不受方向通知滞后影响）。
        let deviceOrientation = physicalOrientation()
        let interfaceOrientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.interfaceOrientation ?? .portrait
        let rotationAngle = CaptureRotation.angle(device: deviceOrientation, interface: interfaceOrientation)
        return await withCheckedContinuation { cont in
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
                // AVCapture 的自然画面以横屏为 0°；每次快门按当前界面方向写入旋转。
                if connection.isVideoRotationAngleSupported(rotationAngle) {
                    connection.videoRotationAngle = rotationAngle
                }
                pendingPhoto = nil
                pendingLiveMovieURL = nil
                captureStartedAt = Date()
                let settings: AVCapturePhotoSettings
                if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.photoQualityPrioritization = .balanced
                if let flash = CameraFlashMode.photoFlashMode(for: flashMode,
                                                              supported: photoOutput.supportedFlashModes) {
                    settings.flashMode = flash
                }
                // AVFoundation raises an Objective-C exception if a Live movie URL
                // is supplied while the output is disabled or suspended.
                // https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/livephotomoviefileurl
                if livePhoto, livePhotoRequested,
                   photoOutput.isLivePhotoCaptureSupported,
                   photoOutput.isLivePhotoCaptureEnabled,
                   !photoOutput.isLivePhotoCaptureSuspended {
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

@available(iOS 18.0, *)
extension CameraController: AVCaptureSessionControlsDelegate {
    nonisolated func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}

    nonisolated func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {
        Task { @MainActor in self.isSystemControlPresented = true }
    }

    nonisolated func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {
        Task { @MainActor in self.isSystemControlPresented = false }
    }

    nonisolated func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {
        Task { @MainActor in self.isSystemControlPresented = false }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraController: AVCapturePhotoCaptureDelegate {
    /// AVFoundation requires this selector whenever livePhotoMovieFileURL is set;
    /// otherwise capturePhoto(with:delegate:) raises an Objective-C exception.
    /// https://developer.apple.com/documentation/avfoundation/avcapturephotocapturedelegate
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
        duration: CMTime,
        photoDisplayTime: CMTime,
        resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            print("[CameraController] Live Photo movie failed: \(error)")
        }
    }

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
            #if DEBUG
            if let captureStartedAt {
                print(String(format: "[CameraController] AV capture finished in %.3fs, live=%@",
                             Date().timeIntervalSince(captureStartedAt),
                             livePhotoRequested ? "true" : "false"))
            }
            captureStartedAt = nil
            #endif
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
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // 始终暂存最近一帧（试片抓帧不依赖滤镜预览是否开启），再转发给预览回调。
        videoHandlerLock.lock()
        _latestPreviewFrame = pixelBuffer
        let handler = _videoFrameHandler
        videoHandlerLock.unlock()
        handler?(pixelBuffer)
    }
}
