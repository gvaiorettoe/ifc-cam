import CoreVideo
import Foundation
import Testing
@testable import IFC_Cam

@Suite("正式拍摄预览配置")
struct FilmPreviewConfigurationTests {
    @Test("无滤镜回退原色；切换 33 和 64 LUT 替换配方且不叠加软件 EV")
    func selectionReplacesConfiguration() throws {
        #expect(try FilmPreviewConfiguration.load(for: nil) == nil)

        let first = try #require(try FilmPreviewConfiguration.load(for: .liunian400))
        #expect(first.profile.id == FilmStock.liunian400.id)
        #expect(first.lut?.size == 33)
        #expect(first.ev == 0)

        let second = try #require(try FilmPreviewConfiguration.load(for: .qingfeng400))
        #expect(second.profile.id == FilmStock.qingfeng400.id)
        #expect(second.lut?.size == 64)
        #expect(second.lut != first.lut)
        #expect(second.ev == 0)
    }

    @Test("相同 BGRA 输入下 GPU 正式预览与成片基础调色逐通道差 ≤1/255",
          arguments: [FilmStock.liunian400, FilmStock.qingfeng400])
    func rendererMatchesBaseGrade(stock: FilmStock) throws {
        let configuration = try #require(try FilmPreviewConfiguration.load(for: stock))
        let renderer = try MetalPreviewRenderer()
        renderer.setConfiguration(configuration)
        renderer.viewport = CGSize(width: 32, height: 32)

        var pixelBuffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        let status = CVPixelBufferCreate(kCFAllocatorDefault, 32, 32,
                                         kCVPixelFormatType_32BGRA, attributes, &pixelBuffer)
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let rgb: [UInt8] = [64, 128, 192]
        for y in 0..<32 {
            for x in 0..<32 {
                let p = base.advanced(by: y * rowBytes + x * 4)
                    .assumingMemoryBound(to: UInt8.self)
                p[0] = rgb[2]  // BGRA 物理字节顺序
                p[1] = rgb[1]
                p[2] = rgb[0]
                p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        renderer.grade(buffer)
        let actual = try #require(renderer.readbackCenterRGBForTesting())
        let input = FloatImage(width: 1, height: 1,
                               pixels: rgb.map { Float($0) / 255 })
        let expected = Pipeline.baseGrade(input, configuration: configuration)
        for channel in 0..<3 {
            #expect(abs(actual[channel] - expected.pixels[channel]) <= 1.0 / 255.0,
                    "\(stock.id) 通道 \(channel)：GPU=\(actual[channel]) CPU=\(expected.pixels[channel])")
        }
    }

    @Test("相册 GPU LUT 与 CPU 完整管线同源，33/64 LUT 像素差 ≤1/255",
          arguments: [FilmStock.liunian400, FilmStock.qingfeng400])
    func galleryMetalGradeMatchesCPU(stock: FilmStock) throws {
        let configuration = try #require(try FilmPreviewConfiguration.load(for: stock))
        let sampler = try MetalLUTSampler()
        var pixels: [Float] = []
        for y in 0..<16 {
            for x in 0..<16 {
                pixels += [Float(x) / 15, Float(y) / 15, Float(x + y) / 30]
            }
        }
        let image = FloatImage(width: 16, height: 16, pixels: pixels)
        let cpu = Pipeline.process(image, configuration: configuration)
        let gpu = Pipeline.process(image, configuration: configuration, sampler: sampler)
        #expect(gpu.status == cpu.status)
        for index in cpu.image.pixels.indices {
            #expect(abs(cpu.image.pixels[index] - gpu.image.pixels[index]) <= 1.0 / 255.0,
                    "\(stock.id) pixel \(index)")
        }
    }
}
