import Testing
@testable import IFC_Cam

@Suite("胶卷架分页")
struct ShelfPagingTests {
    @Test("15 卷一页，超过后才增加页数", arguments: [
        (0, 1), (1, 1), (15, 1), (16, 2), (30, 2), (31, 3),
    ])
    func pageBoundaries(itemCount: Int, expectedPages: Int) {
        #expect(ShelfPaging.pageCount(for: itemCount, capacity: 15) == expectedPages)
    }

    @Test("分类切换或删除后当前页钳制在有效范围")
    func pageClamping() {
        #expect(ShelfPaging.clampedPage(4, itemCount: 16, capacity: 15) == 1)
        #expect(ShelfPaging.clampedPage(-1, itemCount: 16, capacity: 15) == 0)
        #expect(ShelfPaging.clampedPage(1, itemCount: 15, capacity: 15) == 0)
        #expect(ShelfPaging.clampedPage(0, itemCount: 0, capacity: 15) == 0)
    }
}
