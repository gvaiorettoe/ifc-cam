//
//  GalleryDragSelectionTests.swift
//  IFC CamTests
//

import Testing
@testable import IFC_Cam

@Suite("图库滑动多选")
struct GalleryDragSelectionTests {
    private let ids = ["a", "b", "c", "d", "e", "f"]

    @Test("横跨行连续选中，回拖撤回，保留先前选择")
    func selectAndRetract() throws {
        let session = try #require(GalleryDragSelection(
            startID: "b", orderedIDs: ids, selectedIDs: ["f"]))
        #expect(session.selection(through: "e") == ["b", "c", "d", "e", "f"])
        #expect(session.selection(through: "c") == ["b", "c", "f"])
        #expect(session.selection(through: "a") == ["a", "b", "f"])
    }

    @Test("从已选照片拖动可连续取消，回拖恢复原状态")
    func deselectAndRetract() throws {
        let session = try #require(GalleryDragSelection(
            startID: "b", orderedIDs: ids, selectedIDs: ["a", "b", "c", "f"]))
        #expect(session.selection(through: "d") == ["a", "f"])
        #expect(session.selection(through: "b") == ["a", "c", "f"])
    }
}
