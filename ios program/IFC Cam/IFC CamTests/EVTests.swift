//
//  EVTests.swift
//  IFC CamTests
//
//  计划 F3 验证：
//  ① 拍摄期硬件承载 ⇒ 管线 EV / 落盘 render_ev_bias 恒为 0（杜绝双重补偿）
//  ② 软件承载（后期重调）⇒ 管线线性光乘算，采样点 0.5+1EV≈0.6858，0.9+3EV 不提前截断
//  ③ render_ev_bias 落库可回读
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("F3 EV 语义")
struct EVTests {

    // MARK: 互斥规则（验证目标 1/3）

    @Test("拍摄期硬件承载：软件侧 EV 恒为 0（杜绝双重欠曝/过曝）")
    func hardwareCarryMutex() {
        var ev = Float(-3)
        while ev <= 3 {
            #expect(EVCompensation.softwareEV(hardwareBiasApplied: true, userEV: ev) == 0)
            ev += 0.5
        }
    }

    @Test("硬件未承载：软件侧承担夹取后的用户 EV（后期重调路径）")
    func softwareCarry() {
        #expect(EVCompensation.softwareEV(hardwareBiasApplied: false, userEV: 1.0) == 1.0)
        #expect(EVCompensation.softwareEV(hardwareBiasApplied: false, userEV: -2.5) == -2.5)
        #expect(EVCompensation.softwareEV(hardwareBiasApplied: false, userEV: 0) == 0)
    }

    @Test("滑杆范围夹取 ±3")
    func sliderClamp() {
        #expect(EVCompensation.clampToSlider(5) == 3)
        #expect(EVCompensation.clampToSlider(-5) == -3)
        #expect(EVCompensation.clampToSlider(0.7) == 0.7)
        #expect(EVCompensation.softwareEV(hardwareBiasApplied: false, userEV: 9.9) == 3)
    }

    // MARK: 数值采样点（验证目标 2，与 Web exposure.py 对齐）

    @Test("线性光增益：+1EV ×2、−1EV ×0.5、0EV ×1")
    func linearGain() {
        #expect(abs(EVCompensation.linearGain(forEV: 1) - 2.0) < 1e-6)
        #expect(abs(EVCompensation.linearGain(forEV: -1) - 0.5) < 1e-6)
        #expect(abs(EVCompensation.linearGain(forEV: 0) - 1.0) < 1e-6)
    }

    @Test("采样点：0.5+1EV≈0.6858；0.1−1EV≈0.0611；0.9+3EV≈2.2164 不提前截断")
    func samplePoints() {
        let halfEV1 = Pipeline.applyEV(FloatImage(width: 1, height: 1, repeating: 0.5), ev: 1)
        #expect(abs(halfEV1.pixels[0] - 0.6858361) < 1e-3)

        let lowEV = Pipeline.applyEV(FloatImage(width: 1, height: 1, repeating: 0.1), ev: -1)
        #expect(abs(lowEV.pixels[0] - 0.0611188) < 1e-3)

        let highEV3 = Pipeline.applyEV(FloatImage(width: 1, height: 1, repeating: 0.9), ev: 3)
        #expect(abs(highEV3.pixels[0] - 2.2163856) < 1e-3)
        #expect(highEV3.pixels[0] > 1.0, "0.9+3EV 不得被提前截断到 1.0")
    }

    @Test("EV 直通：ev=0 原样返回")
    func evZeroPassthrough() {
        let img = FloatImage(width: 2, height: 1, pixels: [0.2, 0.4, 0.6, 0.8, 1.0, 0.0])
        #expect(Pipeline.applyEV(img, ev: 0) == img)
    }

    // MARK: 落库（验证目标 1 的持久化侧）

    @Test("render_ev_bias 落库：硬件承载默认 0；软件路径显式值可回读")
    func renderEVBiasPersists() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-f3", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try PhotoStore(directory: dir)
        let hardwareCarried = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 0))
        #expect(hardwareCarried.renderEVBias == 0)

        let softwareEV = EVCompensation.softwareEV(hardwareBiasApplied: false, userEV: 1.5)
        let softwareCarried = try store.savePhoto(
            data: TestImageFactory.makeHEIF(index: 1), renderEVBias: softwareEV
        )
        #expect(softwareCarried.renderEVBias == 1.5)

        let all = try store.allPhotos()
        #expect(all.count == 2)
        #expect(all[0].renderEVBias == 0)
        #expect(all[1].renderEVBias == 1.5)
    }
}
