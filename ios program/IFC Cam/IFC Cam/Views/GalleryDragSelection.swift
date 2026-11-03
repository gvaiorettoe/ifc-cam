//
//  GalleryDragSelection.swift
//  IFC Cam
//
//  拖选是锚点到当前格子的连续区间；回拖时按手势开始前的状态恢复。
//  参考 AssetsPickerViewController 的拖动多选交互：
//  https://github.com/DragonCherry/AssetsPickerViewController
//

struct GalleryDragSelection {
    private let anchorIndex: Int
    private let orderedIDs: [String]
    private let initialSelection: Set<String>
    private let shouldSelect: Bool

    init?(startID: String, orderedIDs: [String], selectedIDs: Set<String>) {
        guard let index = orderedIDs.firstIndex(of: startID) else { return nil }
        anchorIndex = index
        self.orderedIDs = orderedIDs
        initialSelection = selectedIDs
        shouldSelect = !selectedIDs.contains(startID)
    }

    func selection(through currentID: String) -> Set<String>? {
        guard let currentIndex = orderedIDs.firstIndex(of: currentID) else { return nil }
        let range = min(anchorIndex, currentIndex)...max(anchorIndex, currentIndex)
        let draggedIDs = Set(range.map { orderedIDs[$0] })
        return shouldSelect
            ? initialSelection.union(draggedIDs)
            : initialSelection.subtracting(draggedIDs)
    }
}
