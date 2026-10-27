//
//  CameraZoomTests.swift
//  IFC CamTests
//
//  变焦能力分组、吸附与点按循环（对齐 Web camera-zoom.js）：
//  ① 三摄机 [0.5, 1, 2, 4]：广角/标准/长焦三组，长焦组追加 8x 数码锚点，上限 8
//  ② 单摄机：只有标准档、上限 4（对齐 Web standard 配置）
//  ③ 双摄广角机 [0.5, 1, 2]：无长焦档、上限 4
//  ④ 上限地板规则：不低于最高镜头切换点
//  ⑤ 夹取 / 相对距离最近锚点 / ±4% 吸附 / 组内循环
//  ⑥ 标称焦段 mm 映射与 24mm 等效换算回落
//

import AVFoundation
import Foundation
import Testing
@testable import IFC_Cam

@Suite("变焦能力分组、吸附与循环")
struct CameraZoomTests {

    @Test("三摄机 [0.5,1,2,4]：三组分组、长焦含 8x 数码锚点、上限 8")
    func tripleCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [2, 0.5, 4], hardwareMax: 123)
        #expect(cap.switchOverFactors == [0.5, 1, 2, 4])
        #expect(cap.groups == [
            ZoomGroup(id: "wide", anchors: [0.5]),
            ZoomGroup(id: "standard", anchors: [1, 2]),
            ZoomGroup(id: "tele", anchors: [4, 8]),
        ])
        #expect(cap.allAnchors == [0.5, 1, 2, 4, 8])
        #expect(cap.hasTelephoto)
        #expect(cap.maxFactor == 8)
    }

    @Test("5x 长焦机 [0.5,1,2,5]：长焦组 [5,8]、上限 8")
    func telephoto5xCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 5], hardwareMax: 123)
        #expect(cap.groups.last == ZoomGroup(id: "tele", anchors: [5, 8]))
        #expect(cap.maxFactor == 8)
    }

    @Test("单摄机：仅标准档 [1]、无长焦、上限 4")
    func singleCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [], hardwareMax: 16)
        #expect(cap.switchOverFactors == [1])
        #expect(cap.groups == [ZoomGroup(id: "standard", anchors: [1])])
        #expect(!cap.hasTelephoto)
        #expect(cap.maxFactor == 4)
    }

    @Test("双摄广角机 [0.5,1,2]：无长焦档、上限 4")
    func dualWideCamera() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 2], hardwareMax: 90)
        #expect(cap.groups == [
            ZoomGroup(id: "wide", anchors: [0.5]),
            ZoomGroup(id: "standard", anchors: [1, 2]),
        ])
        #expect(!cap.hasTelephoto)
        #expect(cap.maxFactor == 4)
    }

    @Test("上限地板规则：硬件不足时取硬件值，且上限不低于最高切换点")
    func maxFactorRules() {
        let capped = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 5], hardwareMax: 3)
        #expect(capped.maxFactor == 5)
        // 上限未达 8 时不追加 8x 数码锚点
        #expect(capped.groups.last == ZoomGroup(id: "tele", anchors: [5]))
    }

    @Test("夹取：低于首项回首项、高于上限回上限、档间值原样保留")
    func clamping() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 4], hardwareMax: 123)
        #expect(cap.clamp(0.2) == 0.5)
        #expect(cap.clamp(99) == 8)
        #expect(cap.clamp(1.7) == 1.7)
    }

    @Test("最近锚点：按相对距离 |a−z|/a 比较（Web nearestAnchor）")
    func nearestAnchor() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 4], hardwareMax: 123)
        #expect(cap.nearestAnchor(to: 1.2) == 1)
        #expect(cap.nearestAnchor(to: 3.4) == 4)
        #expect(cap.nearestAnchor(to: 3.6) == 4)
        #expect(cap.nearestAnchor(to: 6.9) == 8)
        #expect(cap.nearestAnchor(to: 0.55) == 0.5)
    }

    @Test("吸附判定：相对偏差 ±4% 内吸到锚点，之外不吸")
    func snapping() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 4], hardwareMax: 123)
        #expect(cap.snappedAnchor(for: 1.03) == 1)
        #expect(cap.snappedAnchor(for: 1.05) == nil)
        #expect(cap.snappedAnchor(for: 0.519) == 0.5)
        #expect(cap.snappedAnchor(for: 0.521) == nil)
        #expect(cap.snappedAnchor(for: 7.7) == 8)
        #expect(cap.snappedAnchor(for: 7.6) == nil)
    }

    @Test("胶囊点按：未激活进组内首焦段，已激活在组内循环（Web click 规则）")
    func groupCycling() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 4], hardwareMax: 123)
        // 标准组：1 ↔ 2 循环
        #expect(cap.nextInGroup(groupID: "standard", currentZoom: 1) == 2)
        #expect(cap.nextInGroup(groupID: "standard", currentZoom: 2) == 1)
        // 长焦组：未激活（当前 1x）→ 首焦段 4；4 → 8；8 → 4
        #expect(cap.nextInGroup(groupID: "tele", currentZoom: 1) == 4)
        #expect(cap.nextInGroup(groupID: "tele", currentZoom: 4) == 8)
        #expect(cap.nextInGroup(groupID: "tele", currentZoom: 8) == 4)
        // 未吸附（捏合中途）点广角 → 首焦段 0.5；单焦段组再点仍回首焦段
        #expect(cap.nextInGroup(groupID: "wide", currentZoom: 1.3) == 0.5)
        #expect(cap.nextInGroup(groupID: "wide", currentZoom: 0.5) == 0.5)
        // 未知组与单摄机
        #expect(cap.nextInGroup(groupID: "nope", currentZoom: 1) == nil)
        let single = CameraController.makeZoomCapability(switchOvers: [], hardwareMax: 16)
        #expect(single.nextInGroup(groupID: "standard", currentZoom: 1) == 1)
    }

    @Test("标称焦段：已知倍数取标称 mm，其余按 24mm 等效换算")
    func focalMM() {
        #expect(ZoomCapability.focalMM(for: 0.5) == 13)
        #expect(ZoomCapability.focalMM(for: 1) == 24)
        #expect(ZoomCapability.focalMM(for: 2) == 48)
        #expect(ZoomCapability.focalMM(for: 3) == 77)
        #expect(ZoomCapability.focalMM(for: 4) == 100)
        #expect(ZoomCapability.focalMM(for: 5) == 120)
        #expect(ZoomCapability.focalMM(for: 8) == 200)
        #expect(ZoomCapability.focalMM(for: 1.3) == 31)
        #expect(ZoomCapability.focalMM(for: 2.5) == 60)
    }

    // MARK: - 主摄归一化（Expo expo-camera PR #45409 同款修正）

    @Test("主摄≠1 的虚拟多摄（iPhone 15 Pro+ 语义）：设备倍数 [1,2,6] 按 mainFactor 2 归一化为 [0.5,1,3]")
    func mainFactorNormalization() {
        // 设备坐标：1.0 = 超广角、2.0 = 主摄、6.0 = 3× 长焦；硬件上限 32（设备坐标）
        let cap = CameraController.makeZoomCapability(switchOvers: [1, 2, 6], hardwareMax: 32, mainFactor: 2)
        #expect(cap.mainFactor == 2)
        #expect(cap.switchOverFactors == [0.5, 1, 3])
        #expect(cap.groups == [
            ZoomGroup(id: "wide", anchors: [0.5]),
            ZoomGroup(id: "standard", anchors: [1]),
            ZoomGroup(id: "tele", anchors: [3, 8]),
        ])
        #expect(cap.clamp(0.2) == 0.5)
        #expect(cap.clamp(1) == 1)
        #expect(cap.maxFactor == 8)
    }

    @Test("mainFactor 默认 1：与旧口径一致（回归）")
    func mainFactorDefaultIsOne() {
        let cap = CameraController.makeZoomCapability(switchOvers: [0.5, 1, 2, 4], hardwareMax: 123)
        #expect(cap.mainFactor == 1)
        #expect(cap.switchOverFactors == [0.5, 1, 2, 4])
    }

    @Test("主摄≠1 且归一化硬件上限不足 8：长焦组不追加 8x 数码锚点")
    func mainFactorCappedMax() {
        // 设备坐标 [1,2,10]（0.5×/1×/5×），硬件上限 12 → 归一化上限 6
        let cap = CameraController.makeZoomCapability(switchOvers: [1, 2, 10], hardwareMax: 12, mainFactor: 2)
        #expect(cap.switchOverFactors == [0.5, 1, 5])
        #expect(cap.groups.last == ZoomGroup(id: "tele", anchors: [5]))
        #expect(cap.maxFactor == 6)
    }
}
