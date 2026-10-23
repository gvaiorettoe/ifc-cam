//
//  TwinCollageTests.swift
//  IFC CamTests
//
//  半格拼图（存储方式·拼图）：布局纯逻辑（等宽格/fit 不裁切/齿孔带比例/
//  长边封顶）与端到端 HEIF 合成；拼图落库语义（filmSimID nil、原片不动）；
//  渲染缓存尺寸复用（同格页预热依赖）。
//

import Foundation
import ImageIO
import Testing
import UIKit
@testable import IFC_Cam

/// 串行执行：多个用例并行时各自做 HEIF 编码/解码（ImageIO 并发路径），在模拟器上
/// 偶发导致 swift-testing 断言双求值读到不一致的浮点位模式（位模式打印一致但宏内
/// 判不等，已用预计算布尔值 + 串行化双保险消除）。生产路径本为串行，不受影响。
@Suite("半格拼图", .serialized)
struct TwinCollageTests {

    /// 从合成 HEIF 解出 CGImage（SyntheticCapture 支持自定义尺寸）。
    private func cgImage(index: Int, width: Int, height: Int) throws -> CGImage {
        let data = try SyntheticCapture.makeHEIF(index: index, width: width, height: height)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw TwinCollage.CollageError.decodeFailed
        }
        return image
    }

    @Test("横拍（上下叠）：等宽格、A 在上、上下两条横带齿孔")
    func landscapeStackLayout() throws {
        let a = try cgImage(index: 0, width: 800, height: 600)
        let b = try cgImage(index: 1, width: 800, height: 600)
        let layout = TwinCollage.layout(imageA: a, imageB: b, landscape: true)
        let band = (800 * TwinCollage.bandRatio).rounded()
        #expect(layout.canvas.width == 800 + 2 * band)
        #expect(layout.canvas.height == 1200 + 2 * band)
        #expect(layout.photoA.origin.y == band + 600)   // A 在上（CG 坐标 y 向上）
        #expect(layout.photoB.origin.y == band)
        #expect(layout.photoA.width == 800 && layout.photoB.width == 800)
        #expect(layout.holes.count >= 8)
        for hole in layout.holes {
            #expect(hole.origin.x >= 0 && hole.origin.x + hole.width <= layout.canvas.width)
            #expect(hole.origin.y >= 0 && hole.origin.y + hole.height <= layout.canvas.height)
        }
    }

    @Test("竖拍（左右并）：A 左 B 右、左右两条竖带齿孔、同高居中")
    func portraitSideBySideLayout() throws {
        let a = try cgImage(index: 0, width: 600, height: 800)
        let b = try cgImage(index: 1, width: 600, height: 800)
        let layout = TwinCollage.layout(imageA: a, imageB: b, landscape: false)
        let band = (600 * TwinCollage.bandRatio).rounded()
        #expect(layout.canvas.width == 1200 + 2 * band)
        #expect(layout.canvas.height == 800 + 2 * band)
        #expect(layout.photoA.origin.x == band)
        #expect(layout.photoB.origin.x == band + 600)
        #expect(layout.photoA.origin.y == band && layout.photoB.origin.y == band)
        #expect(layout.holes.count >= 8)
        for hole in layout.holes {
            // 竖带：齿孔 x 只落在左右两条带内
            let rightEdge = hole.origin.x + hole.width
            let leftBandEdge = band + 1
            let rightBandStart = layout.canvas.width - band - 1
            let inLeftBand = rightEdge <= leftBandEdge
            let inRightBand = hole.origin.x >= rightBandStart
            #expect(inLeftBand || inRightBand)
        }
    }

    @Test("混合画幅：第一张横拍驱动上下叠，窄图同宽不放大")
    func mixedAspectLayout() throws {
        let a = try cgImage(index: 0, width: 800, height: 600)
        let b = try cgImage(index: 1, width: 600, height: 800)
        let layout = TwinCollage.layout(imageA: a, imageB: b, landscape: true)
        let band = (600 * TwinCollage.bandRatio).rounded()
        let fitHA = 600.0 * 600 / 800   // 450
        let expectedW = 600 + 2 * band
        let expectedH = fitHA + 800 + 2 * band
        #expect(layout.canvas.width == expectedW)
        // 预计算布尔值：避免 swift-testing 宏对表达式双求值（见套件注释）
        let heightsEqual = layout.canvas.height == expectedH
        #expect(heightsEqual)
        #expect(layout.photoA.origin.y == band + 800)
        let photoASize = CGSize(width: 600, height: fitHA)
        #expect(layout.photoA.size == photoASize)
        let photoBSize = CGSize(width: 600, height: 800)
        #expect(layout.photoB.size == photoBSize)
    }

    @Test("长边封顶：超 2400 的画布等比缩小，齿孔同步缩放")
    func longEdgeCap() throws {
        let a = try cgImage(index: 0, width: 1200, height: 1200)
        let b = try cgImage(index: 1, width: 1200, height: 1200)
        let layout = TwinCollage.layout(imageA: a, imageB: b, landscape: false)
        let band = (1200 * TwinCollage.bandRatio).rounded()
        let rawWidth = 2 * 1200 + 2 * band
        let scale = TwinCollage.maxLongEdge / rawWidth
        #expect(layout.canvas.width == TwinCollage.maxLongEdge)
        #expect(layout.canvas.height <= TwinCollage.maxLongEdge)
        let holeRaw = (band * 8 / 14).rounded()
        let expectedHole = (holeRaw * scale).rounded()
        let holesScaled = layout.holes.allSatisfy { hole in
            hole.width == expectedHole && hole.height == expectedHole
        }
        #expect(holesScaled)
    }

    @Test("端到端：两张合成图 → 拼图 HEIF 尺寸正确、可解码、方向为正")
    func renderEndToEnd() throws {
        let dataA = try SyntheticCapture.makeHEIF(index: 0, width: 800, height: 600)
        let dataB = try SyntheticCapture.makeHEIF(index: 1, width: 800, height: 600)
        let band = (800 * TwinCollage.bandRatio).rounded()
        // 横拍上下叠：928×1328；竖拍左右并：1728×728
        for landscape in [true, false] {
            let output = try TwinCollage.render(photoA: dataA, photoB: dataB, landscape: landscape)
            let expectedW = landscape ? 800 + 2 * band : 1600 + 2 * band
            let expectedH = landscape ? 1200 + 2 * band : 600 + 2 * band
            #expect(output.width == Int32(expectedW))
            #expect(output.height == Int32(expectedH))
            // 无 EXIF 方向的成片：按原尺寸解码成功（方向为正，不旋转）
            let decoded = try ImageCodec.decodeRGB8(output.data)
            #expect(decoded.width == Int(output.width))
            #expect(decoded.height == Int(output.height))
        }
    }

    @Test("拼图落库：filmSimID 为 nil、不入同格组、删除不影响两张原片")
    @MainActor
    func saveCollageRecord() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-collage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        let groupID = UUID().uuidString
        let capturedA = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 1),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
        let capturedB = CapturedPhoto(
            data: try TestImageFactory.makeHEIF(index: 2),
            orientation: 1,
            width: Int32(TestImageFactory.width),
            height: Int32(TestImageFactory.height)
        )
        let a = try await library.save(capturedA, filmSimID: "qingfeng400", halfframeGroupID: groupID)
        let b = try await library.save(capturedB, filmSimID: "qingfeng400", halfframeGroupID: groupID)
        let collageData = try TestImageFactory.makeHEIF(index: 7)
        let collage = try await library.saveTwinCollage(
            heicData: collageData, width: Int32(TestImageFactory.width), height: Int32(TestImageFactory.height))

        #expect(collage.filmSimID == nil)
        #expect(collage.halfframeGroupID == nil)
        #expect(library.photos.map(\.id) == [collage.id, b.id, a.id])
        try await library.delete(photoID: collage.id)
        #expect(library.photos.map(\.id) == [b.id, a.id])
    }

    @Test("渲染缓存尺寸复用：先 720 后 360 不重跑管线，同键二次请求同字节")
    @MainActor
    func cacheSizeReuse() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-reuse-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        let saved = try await library.save(
            CapturedPhoto(
                data: try TestImageFactory.makeHEIF(index: 3),
                orientation: 1,
                width: Int32(TestImageFactory.width),
                height: Int32(TestImageFactory.height)
            ),
            filmSimID: nil
        )
        let large = try await library.renderedImageData(for: saved, maxPixelSize: 720)
        let small = try await library.renderedImageData(for: saved, maxPixelSize: 360)
        let decodedSmall = try ImageCodec.decode(small)
        #expect(max(decodedSmall.width, decodedSmall.height) <= 360)
        // 复用路径产物也入缓存：同键重复请求字节一致
        let smallAgain = try await library.renderedImageData(for: saved, maxPixelSize: 360)
        #expect(small == smallAgain)
        let largeAgain = try await library.renderedImageData(for: saved, maxPixelSize: 720)
        #expect(large == largeAgain)
    }
}
