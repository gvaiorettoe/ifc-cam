//
//  BundledFilmCatalogTests.swift
//  IFC CamTests
//
//  内置胶卷目录完整性：FilmStock.allStocks 中每一卷都必须
//  有同 id 的配方 yaml、可解析的 .cube，且直出管线产出有限且在 [0,1] 内。
//  覆盖 2026-10-21 接入的 16 款实验室卷（scripts/convert_lab_luts.py 转换产物）。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("内置胶卷目录")
struct BundledFilmCatalogTests {

    @Test("卷 id 全局唯一")
    func uniqueIDs() {
        let ids = FilmStock.allStocks.map(\.id)
        #expect(Set(ids).count == ids.count, "FilmStock.id 存在重复")
    }

    @Test("实验室卷为 16 款，目录合计 19 款")
    func catalogSize() {
        #expect(FilmStock.labStocks.count == 16)
        #expect(FilmStock.allStocks.count == FilmStock.freeStocks.count + 16)
    }

    @Test("每卷配方可加载且与 FilmStock 字段一致", arguments: FilmStock.allStocks)
    func profileMatchesStock(stock: FilmStock) throws {
        let profile = try loadBundledProfile(stock.id)
        #expect(profile.id == stock.id)
        #expect(profile.name == stock.displayName)
        #expect(profile.iso == stock.iso)
        #expect(profile.kind == "builtin")
        #expect(profile.lutFile == "\(stock.id).cube")
        #expect(!stock.descriptionKey.isEmpty)
    }

    @Test("每卷 LUT 可解析且尺寸合法", arguments: FilmStock.allStocks)
    func lutParses(stock: FilmStock) throws {
        let lut = try loadBundledLUT("\(stock.id).cube")
        #expect((2...64).contains(lut.size))
        #expect(lut.data.count == lut.size * lut.size * lut.size * 3)
        #expect(lut.data.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    @Test("每卷直出管线：渐变色卡输出有限、在值域内、QC 不降级", arguments: FilmStock.allStocks)
    func pipelineProducesValidOutput(stock: FilmStock) throws {
        // 64×64 合成渐变（含明暗与色彩内容，QC 的「有内容」判定可通过）
        let n = 64
        var pixels = [Float](repeating: 0, count: n * n * 3)
        for y in 0..<n {
            for x in 0..<n {
                let base = (y * n + x) * 3
                pixels[base] = Float(x) / Float(n - 1)
                pixels[base + 1] = Float(y) / Float(n - 1)
                pixels[base + 2] = Float((x + y) % n) / Float(n - 1)
            }
        }
        let image = FloatImage(width: n, height: n, pixels: pixels)
        let profile = try loadBundledProfile(stock.id)
        let lut = try loadBundledLUT("\(stock.id).cube")
        let result = Pipeline.process(image, configuration: .init(
            profile: profile, lut: lut, ev: 0, seed: baselineSeed))
        #expect(result.status == .full, "\(stock.id) 触发了降级：\(result.qcReasons)")
        #expect(result.image.pixels.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    @Test("重采样自 65 的两卷保持风格特征（暗部与高光不回退为恒等）")
    func resampledLUTsStayDistinctive() throws {
        for id in ["qingfeng400", "yinmu250"] {
            let lut = try loadBundledLUT("\(id).cube")
            #expect(lut.size == 64)
            // 中灰经 LUT 后应明显偏离恒等（风格存在），而不是贴回输入
            let gray = FloatImage(width: 1, height: 1, repeating: 0.5)
            let out = Pipeline.applyLUT(gray, lut: lut)
            let maxShift = (0..<3).map { abs(out.pixels[$0] - 0.5) }.max() ?? 0
            #expect(maxShift > 0.01, "\(id) 中灰无偏移，疑似恒等 LUT")
        }
    }
}
