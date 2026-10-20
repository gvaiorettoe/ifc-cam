//
//  EVCompensation.swift
//  IFC Cam
//
//  计划 F3：EV ±3 语义的单一真源。
//  拍摄期硬件承载（AVCaptureDevice.setExposureTargetBias）⇒ 管线 EV 恒 0、落盘 render_ev_bias = 0；
//  仅硬件未承载（设备不支持 / 后期非破坏性重调）才由管线在线性光乘算（0.5+1EV → 0.6858，不提前截断）。
//  纯计算、不依赖 AVFoundation，供单元测试直接断言。
//

import Foundation

/// EV 互斥规则与数值换算。nonisolated：纯计算不占主 Actor。
nonisolated enum EVCompensation {

    /// 拍摄界面滑杆范围（设计文档 §5.6：EV ±3）。
    static let sliderRange: ClosedRange<Float> = -3.0 ... 3.0

    /// 滑杆值夹取到 ±3。
    static func clampToSlider(_ ev: Float) -> Float {
        min(max(ev, sliderRange.lowerBound), sliderRange.upperBound)
    }

    /// 线性光增益：+1 EV ⇒ ×2（与 Web exposure.py 一致）。
    static func linearGain(forEV ev: Float) -> Float {
        Float(pow(2.0, Double(ev)))
    }

    /// 一次拍摄 EV 请求的裁决结果：硬件下多少、软件（管线 + 落盘 render_ev_bias）留多少。
    struct CaptureResolution: Equatable, Sendable {
        /// 实际下到 AVCaptureDevice.setExposureTargetBias 的值（经滑杆 ±3 与设备范围双重夹取）。
        let captureBias: Float
        /// 软件侧承担的 EV（写 Pipeline.Configuration.ev 与 photos.render_ev_bias）。
        /// 硬件已足额承载 ⇒ 0；设备范围不足的差额由软件补足——补足部分不是双重补偿，
        /// 是硬件够不着的残余量（iPhone 实测范围 ±8 覆盖滑杆 ±3，正常路径恒为 0）。
        let renderBias: Float
    }

    /// 拍摄期 EV 权属裁决——互斥核心：
    /// 硬件承载的部分软件恒为 0（像素在传感器层面已按目标曝光，管线再乘就是双重补偿）；
    /// 硬件不承载（设备不支持）时全部转软件；设备范围夹取导致的差额也转软件补足。
    /// CameraController 下硬件、写库侧写 render_ev_bias、管线读 Configuration.ev 都经此函数。
    /// - Parameter deviceRange: 设备 minExposureTargetBias…maxExposureTargetBias；缺省按滑杆范围（测试/无设备时用）。
    static func resolveCapture(
        requestedEV: Float,
        hardwareSupported: Bool,
        deviceRange: ClosedRange<Float> = sliderRange
    ) -> CaptureResolution {
        let target = clampToSlider(requestedEV)
        guard hardwareSupported else {
            return CaptureResolution(captureBias: 0, renderBias: target)
        }
        let captureBias = min(max(target, deviceRange.lowerBound), deviceRange.upperBound)
        return CaptureResolution(captureBias: captureBias, renderBias: target - captureBias)
    }

    /// 软件侧（管线 + 落盘 render_ev_bias）应承担的 EV——二元简版（后期重调、无设备信息时用）。
    /// 与 resolveCapture 同一裁决（设备范围缺省按滑杆 ±3，硬件承载 ⇒ 0），不从两处各写一套规则。
    static func softwareEV(hardwareBiasApplied: Bool, userEV: Float) -> Float {
        resolveCapture(requestedEV: userEV, hardwareSupported: hardwareBiasApplied).renderBias
    }
}
