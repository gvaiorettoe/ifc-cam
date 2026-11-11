//
//  StatusBarSampling.swift
//  IFC CamUITests
//
//  状态栏颜色回归的共用工具：XCUITest 读不到颜色，改为采样截图左上角
//  （状态栏时间所在）区域的灰度。黑底页上应有接近白色的像素，浅色页上应有深色像素。
//

import UIKit
import XCTest

extension XCUIApplication {
    /// 时间区域最暗 / 最亮像素的灰度（0–255）。
    func statusBarClockExtremes() -> (min: Int, max: Int) {
        guard let image = screenshot().image.cgImage else { return (255, 0) }
        let width = Int(Double(image.width) * 0.30)
        let height = Int(Double(image.height) * 0.045)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return (255, 0) }
        // CGContext 原点在左下：整图下移，让截图顶端那一条落进画布
        context.draw(image, in: CGRect(x: 0, y: height - image.height, width: image.width, height: image.height))
        let pixels = UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: width * height),
                                         count: width * height)
        return (Int(pixels.min() ?? 255), Int(pixels.max() ?? 0))
    }

    /// 黑底页：状态栏刷新可能晚一两帧，最多等 3 秒，等到时间文字变亮；返回最后读到的最亮值。
    func waitForLightStatusBarText(above threshold: Int = 200) -> Int {
        var brightest = 0
        for _ in 0..<15 {
            brightest = statusBarClockExtremes().max
            if brightest > threshold { break }
            usleep(200_000)
        }
        return brightest
    }

    /// 浅色页：最多等 3 秒，等到时间区域出现深色像素；返回最后读到的最暗值。
    func waitForDarkStatusBarText(below threshold: Int = 60) -> Int {
        var darkest = 255
        for _ in 0..<15 {
            darkest = statusBarClockExtremes().min
            if darkest < threshold { break }
            usleep(200_000)
        }
        return darkest
    }
}
