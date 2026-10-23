//
//  CaptureOrientationTests.swift
//  IFC CamTests
//
//  拍摄握持方向（W10 竖横混拍）：重力向量 → 物理方向的纯逻辑验证，
//  以及该方向与既有旋转角映射（CaptureRotation.angle）的衔接。
//

import Foundation
import Testing
import UIKit
@testable import IFC_Cam

@Suite("握持方向推断")
struct CaptureOrientationTests {

    @Test("竖持：重力沿 −y → portrait")
    func portraitUpright() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0, gravityY: -1, gravityZ: 0) == .portrait)
    }

    @Test("倒竖：重力沿 +y → portraitUpsideDown")
    func portraitUpsideDown() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0, gravityY: 1, gravityZ: 0) == .portraitUpsideDown)
    }

    @Test("横持（home 键在右）：重力沿 −x → landscapeLeft")
    func landscapeLeft() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: -1, gravityY: 0, gravityZ: 0) == .landscapeLeft)
    }

    @Test("横持（home 键在左）：重力沿 +x → landscapeRight")
    func landscapeRight() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: 1, gravityY: 0, gravityZ: 0) == .landscapeRight)
    }

    @Test("平放 faceUp/faceDown 返回 nil（不可作为快门方向）")
    func flatReturnsNil() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0, gravityY: 0, gravityZ: -1) == nil)
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0, gravityY: 0, gravityZ: 1) == nil)
    }

    @Test("斜持过渡态：主导轴不足返回 nil，主导轴明确按轴判定")
    func tiltedGravity() {
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0.5, gravityY: -0.5, gravityZ: 0) == nil)
        #expect(CaptureOrientation.deviceOrientation(gravityX: 0.6, gravityY: -0.8, gravityZ: 0.3) == .portrait)
        #expect(CaptureOrientation.deviceOrientation(gravityX: -0.75, gravityY: -0.65, gravityZ: 0) == .landscapeLeft)
    }

    @Test("重力方向与既有旋转角映射衔接：横持 0°、竖持 90°")
    func matchesCaptureRotation() {
        let left = CaptureOrientation.deviceOrientation(gravityX: -1, gravityY: 0, gravityZ: 0)
        let portrait = CaptureOrientation.deviceOrientation(gravityX: 0, gravityY: -1, gravityZ: 0)
        #expect(CaptureRotation.angle(device: left ?? .unknown, interface: .portrait) == 0)
        #expect(CaptureRotation.angle(device: portrait ?? .unknown, interface: .portrait) == 90)
    }
}
