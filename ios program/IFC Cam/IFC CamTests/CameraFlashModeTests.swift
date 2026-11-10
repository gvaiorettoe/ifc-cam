//
//  CameraFlashModeTests.swift
//  IFC CamTests
//
//  闪光灯档位：拍摄页三档循环、映射到 AVFoundation，以及「仅在当前镜头支持时写入
//  AVCapturePhotoSettings.flashMode」——写入不支持的档位会让 capturePhoto 抛异常。
//  真实闪光是否触发属相机硬件行为，另做真机验证。
//

import AVFoundation
import Testing
@testable import IFC_Cam

@Suite("闪光灯档位")
struct CameraFlashModeTests {

    @Test("点按循环：自动 → 开 → 关 → 自动")
    func cyclesThroughModes() {
        #expect(CameraFlashMode.auto.next == .on)
        #expect(CameraFlashMode.on.next == .off)
        #expect(CameraFlashMode.off.next == .auto)
    }

    @Test("三档映射到对应的 AVCaptureDevice.FlashMode")
    func mapsToCaptureModes() {
        #expect(CameraFlashMode.auto.captureMode == .auto)
        #expect(CameraFlashMode.on.captureMode == .on)
        #expect(CameraFlashMode.off.captureMode == .off)
    }

    @Test("镜头支持所选档位时写入该档位")
    func appliesSupportedMode() {
        let rear: [AVCaptureDevice.FlashMode] = [.off, .on, .auto]
        #expect(CameraFlashMode.photoFlashMode(for: .on, supported: rear) == .on)
        #expect(CameraFlashMode.photoFlashMode(for: .auto, supported: rear) == .auto)
        #expect(CameraFlashMode.photoFlashMode(for: .off, supported: rear) == .off)
    }

    @Test("镜头不支持所选档位（如无闪光灯的前摄）时不写入")
    func skipsUnsupportedMode() {
        #expect(CameraFlashMode.photoFlashMode(for: .on, supported: []) == nil)
        #expect(CameraFlashMode.photoFlashMode(for: .auto, supported: [.off]) == nil)
    }
}
