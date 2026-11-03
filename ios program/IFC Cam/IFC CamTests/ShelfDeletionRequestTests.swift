import Testing
@testable import IFC_Cam

struct ShelfDeletionRequestTests {
    @Test func requestKeepsExactRollIdentity() {
        let request = ShelfDeletionRequest(rollID: 16, rollName: "Shelf 16")

        #expect(request.rollID == 16)
        #expect(request.rollName == "Shelf 16")
        #expect(request != ShelfDeletionRequest(rollID: 17, rollName: "Shelf 17"))
    }
}
