//
//  MemoryClustererTests.swift
//  IFC CamTests
//
//  回忆六件套 ④⑤：Union-Find 聚类与精选排名。
//  ④ 置换不变：输入顺序打乱 → 簇划分与代表帧完全一致（修贪心顺序依赖）；
//     代表帧按质量分（决胜时间、id）；时间窗/地点规则与视觉签名阈值同 Web 基线。
//  ⑤ 收藏比例制：低质量收藏项永不超过高质量未收藏项（加成帽 25%）；
//     无质量（0 分）收藏项不得凭空靠前。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("回忆聚类：Union-Find 与精选比例制")
struct MemoryClustererTests {

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func photo(_ id: String, hoursOffset: Double = 0, place: String? = nil,
                       dhash: UInt64 = 0, quality: Double = 0.5) -> ClusterPhoto {
        ClusterPhoto(
            id: id,
            takenAt: t0.addingTimeInterval(hoursOffset * 3600),
            latitude: nil, longitude: nil, locationName: place,
            signature: VisualSignature(dhash: dhash, meanColor: (0.5, 0.5, 0.5)),
            quality: quality
        )
    }

    // MARK: - ④ Union-Find

    @Test("置换不变：打乱输入顺序，簇成员与代表帧完全一致")
    func permutationInvariance() {
        // 三张同签名（dhash 相同 → 相似）48h 内；D 孤立（dhash 全反 → 不相似）
        let a = photo("a", hoursOffset: 0, dhash: 0b1010, quality: 0.9)
        let b = photo("b", hoursOffset: 20, dhash: 0b1010, quality: 0.3)
        let c = photo("c", hoursOffset: 40, dhash: 0b1010, quality: 0.6)
        let d = photo("d", hoursOffset: 10, dhash: ~0b1010 as UInt64, quality: 1.0)
        let input = [a, b, c, d]

        let baseline = MemoryClusterer.cluster(input)
        for permutation in [input.reversed(), [c, a, d, b], [d, c, b, a], [b, d, a, c]] {
            #expect(MemoryClusterer.cluster(Array(permutation)) == baseline)
        }
        #expect(baseline.count == 1)
        #expect(baseline[0].photoIDs == ["c", "b", "a"])       // 成员时间新→旧
        #expect(baseline[0].representativeID == "a")            // 质量最高
    }

    @Test("链式合并：A~B 相似、B~C 相似 → 三者同簇（并查集传递，贪心种子做不到）")
    func transitiveUnion() {
        // A 与 C 时间差 50h（>48h 窗）但各与 B 在窗内；签名全同
        let a = photo("a", hoursOffset: 0)
        let b = photo("b", hoursOffset: 26)
        let c = photo("c", hoursOffset: 50)
        let clusters = MemoryClusterer.cluster([a, b, c])
        #expect(clusters.count == 1)
        #expect(Set(clusters[0].photoIDs) == ["a", "b", "c"])
    }

    @Test("地点规则：双方都命名且不同地不并簇；同地放宽到 7 天")
    func placeRules() {
        // 同签名、5 天差：不同地 → 不并
        let a = photo("a", hoursOffset: 0, place: "上海")
        let b = photo("b", hoursOffset: 120, place: "昆明")
        #expect(MemoryClusterer.cluster([a, b]).isEmpty)
        // 同地：5 天差仍并
        let c = photo("c", hoursOffset: 0, place: "上海")
        let d = photo("d", hoursOffset: 120, place: "上海")
        #expect(MemoryClusterer.cluster([c, d]).count == 1)
    }

    @Test("签名阈值与 Web 一致：dhash≤18 且色距≤0.28 相似；超界不相似；nil 签名不相似")
    func signatureThresholds() {
        let base = VisualSignature(dhash: 0, meanColor: (0.5, 0.5, 0.5))
        // dhash 为位掩码：汉明距 = 置位数。(1<<18)-1 = 低 18 位全置位 → 距 0 掩码恰为 18
        #expect(VisualSignature.similar(base, VisualSignature(dhash: (1 << 18) - 1, meanColor: (0.5, 0.5, 0.5))))
        #expect(!VisualSignature.similar(base, VisualSignature(dhash: (1 << 19) - 1, meanColor: (0.5, 0.5, 0.5))))
        #expect(VisualSignature.similar(base, VisualSignature(dhash: (1 << 8) - 1, meanColor: (0.9, 0.5, 0.5))))  // 低形状距宽色距
        #expect(!VisualSignature.similar(base, nil))
    }

    // MARK: - ⑤ 收藏比例制

    @Test("比例制：低质量收藏项永不超过高质量未收藏项（帽 25%）；0 分收藏项不得靠前")
    func favoriteBoostIsBounded() {
        // 收藏 q=0.5 → 0.625；未收藏 q=0.8 仍胜；未收藏 q=0.45 输
        #expect(HighlightRanker.score(quality: 0.5, isFavorite: true) == 0.625)
        #expect(HighlightRanker.score(quality: 0.8, isFavorite: false)
                > HighlightRanker.score(quality: 0.5, isFavorite: true))
        #expect(HighlightRanker.score(quality: 0.45, isFavorite: false)
                < HighlightRanker.score(quality: 0.5, isFavorite: true))
        // 帽生效：boostCap 传再大也钳在 25%
        #expect(HighlightRanker.score(quality: 0.5, isFavorite: true, boostCap: 99) == 0.625)
        // 0 分收藏项：加成后仍 0——爱心一票不得凭空压过任何有质量的未收藏项
        #expect(HighlightRanker.score(quality: 0, isFavorite: true) == 0)
        #expect(HighlightRanker.score(quality: 0.01, isFavorite: false) > 0)
    }
}
