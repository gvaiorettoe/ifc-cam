//
//  CameraZoomTests.swift
//  IFC CamTests
//
//  变焦能力分组与夹取（决策 D3：广角/标准/长焦分组；无长焦机型去档留数码变焦）：
//  ① 三摄机 [0.5, 1, 2, 5]：三档分组正确、上限夹 15、含 1x
//  ② 单摄机（无切换点）：只有 1x、无长焦档、数码变焦上限仍在
//  ③ 双摄广角机 [0.5, 1, 2]：无长焦档（2x 归标准）
//  ④ 夹取：低于首项 / 高于上限 / 档间值保留
//  ⑤ 焦段标签：整数去小数、一位小数保留
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("变焦能力分组与夹取")
struct CameraZoomTests {

    @Test("三摄机：三档分组、上限夹 15、必含 1x")
    func tripleCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [2, 0.5, 5], hardwareMax: 123)
        #expect(cap.switchOverFactors == [0.5, 1, 2, 5])
        #expect(cap.ultrawide == [0.5])
        #expect(cap.standard == [1, 2])
        #expect(cap.telephoto == [5])
        #expect(cap.hasTelephoto == true)
        #expect(cap.maxFactor == 15)
    }

    @Test("单摄机：仅 1x、无长焦档、数码上限保留")
    func singleCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [], hardwareMax: 16)
        #expect(cap.switchOverFactors == [1])
        #expect(cap.ultrawide.isEmpty)
        #expect(cap.standard == [1])
        #expect(cap.hasTelephoto == false)
        #expect(cap.maxFactor == 15)
    }

    @Test("双摄广角机：2x 归标准档、无长焦档")
    func dualWideCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 2], hardwareMax: 90)
        #expect(cap.switchOverFactors == [0.5, 1, 2])
        #expect(cap.telephoto.isEmpty)
        #expect(cap.hasTelephoto == false)
    }

    @Test("硬件上限不足 15x 时取硬件值；切换点超过上限时上限不低于最高焦段")
    func maxFactorRules() {
        let capped = CameraController.makeZoomCapability(switchOvers: [1], hardwareMax: 8)
        #expect(capped.maxFactor == 8)
        let teleFirst = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 5], hardwareMax: 3)
        #expect(teleFirst.maxFactor == 5)
    }

    @Test("夹取：低于首项回首项、高于上限回上限、档间值原样保留")
    func clamping() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 5], hardwareMax: 123)
        #expect(cap.clamp(0.2) == 0.5)
        #expect(cap.clamp(99) == 15)
        #expect(cap.clamp(1.7) == 1.7)
    }

    @Test("最近切换点：胶囊高亮跟随连续缩放")
    func nearest() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 5], hardwareMax: 123)
        #expect(cap.nearestSwitchOver(to: 1.2) == 1)
        #expect(cap.nearestSwitchOver(to: 3.4) == 2)
        #expect(cap.nearestSwitchOver(to: 3.6) == 5)
    }

    @Test("焦段标签：整数去小数点、小数保留")
    func labels() {
        #expect(NormalCameraView.zoomLabel(1) == "1×")
        #expect(NormalCameraView.zoomLabel(0.5) == "0.5×")
        #expect(NormalCameraView.zoomLabel(2) == "2×")
        #expect(NormalCameraView.zoomLabel(2.5) == "2.5×")
    }
}
