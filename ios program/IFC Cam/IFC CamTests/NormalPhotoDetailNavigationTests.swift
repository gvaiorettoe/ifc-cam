import Foundation
import Testing
@testable import IFC_Cam

/// 详情页删除后翻页规则（对齐苹果相册 / Web 查看器）：
/// 删除后优先切到下一张；删的是末张则切到上一张；删光才退回相册。
@Suite("NormalPhotoDetailView 删除后翻页")
struct NormalPhotoDetailNavigationTests {
    @Test("删中间一张：切到下一张")
    func middleGoesNext() {
        // 原列表 [a, b, c, d] 删除 b（下标 1）后剩余 [a, c, d] → 应切到 c
        let remaining = ["a", "c", "d"]
        #expect(NormalPhotoDetailView.nextID(afterDeleting: 1, remainingIDs: remaining) == "c")
    }

    @Test("删第一张：切到新的第一张")
    func firstGoesNext() {
        let remaining = ["b", "c"]
        #expect(NormalPhotoDetailView.nextID(afterDeleting: 0, remainingIDs: remaining) == "b")
    }

    @Test("删末张：切到上一张")
    func lastGoesPrevious() {
        let remaining = ["a", "b"]
        #expect(NormalPhotoDetailView.nextID(afterDeleting: 2, remainingIDs: remaining) == "b")
    }

    @Test("删光最后一张：返回 nil（退回相册）")
    func emptyReturnsNil() {
        #expect(NormalPhotoDetailView.nextID(afterDeleting: 0, remainingIDs: []) == nil)
    }

    @Test("索引缺失：返回 nil（退回相册）")
    func missingIndexReturnsNil() {
        #expect(NormalPhotoDetailView.nextID(afterDeleting: nil, remainingIDs: ["a"]) == nil)
    }
}
