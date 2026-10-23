//
//  CaptureOrientation.swift
//  IFC Cam
//
//  拍摄握持方向推断（W10 竖横混拍）：重力向量 → 物理方向，纯逻辑可单测。
//  界面可能锁竖屏、UIDevice 方向通知可能滞后或停在平放——快门方向一律以
//  运动传感器重力为准（CMMotionManager 加速度计；iOS 对原始运动数据不弹权限，
//  Info.plist 的 NSMotionUsageDescription 为 Apple 建议的用途说明）。
//

import UIKit

enum CaptureOrientation {

    /// 主导轴判定阈值：|z| ≥ 阈值视为平放（faceUp/faceDown）；|x| 或 |y| 都不够强
    /// （斜持过渡态）也返回 nil，由调用方回落上次已知方向。
    static let dominanceThreshold = 0.7

    /// CMMotionManager 加速度计坐标（+x 右、+y 上、+z 出屏幕）→ UIDeviceOrientation：
    /// 竖持 y≈−1 → portrait；倒竖 y≈1 → portraitUpsideDown；
    /// 横持（home 键在右）x≈−1 → landscapeLeft；横持（home 键在左）x≈1 → landscapeRight。
    /// 平放或方向不明确返回 nil（faceUp/faceDown 与过渡态都不可作为快门方向）。
    static func deviceOrientation(
        gravityX x: Double, gravityY y: Double, gravityZ z: Double
    ) -> UIDeviceOrientation? {
        guard abs(z) < dominanceThreshold else { return nil }
        guard abs(x) >= dominanceThreshold || abs(y) >= dominanceThreshold else { return nil }
        if abs(x) >= abs(y) { return x > 0 ? .landscapeRight : .landscapeLeft }
        return y > 0 ? .portraitUpsideDown : .portrait
    }
}
