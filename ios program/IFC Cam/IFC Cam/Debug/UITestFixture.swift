//
//  UITestFixture.swift
//  IFC Cam（仅 DEBUG）
//
//  UI 测试夹具路径：App 接真实持久层后，XCUITest 需要确定性数据环境。
//  启动参数 `-UITestFixture <mode>`：
//  - empty：建库前清空 Documents/rolls 与 Documents/photos（确定性空 App）；
//  - seeded：清空后写入种子（一卷拍摄中 + 一卷已成片含旁注与成片 + 一卷导入卷）。
//  与 G2PreviewMode 并列，二者互不排斥（G2 走预览根视图与格子柜种子）。
//  夹具模式下冲扫通知静默（SilentDevelopNotifier），避免系统权限框打断走查。
//

#if DEBUG
import Foundation
import UserNotifications

enum UITestFixtureMode: String {
    case empty
    case seeded
    /// 真机权限验收（麦克风拒绝路径）：清空 + 一卷半格在拍且 A 格已拍（旁注/语音可达）。
    case twinRoll
    /// 图库照片页走查（浏览/选片/详情）：清空普通照片库后种 3 张确定性合成原片。
    /// 模拟器无法配置真实相机输入，普通模式拍摄不可用，故直接种库。
    case normalSeed
    /// 17 卷已成片：胶卷架两页、页内拖拽与空格放置。
    case shelfPaging

    static var current: UITestFixtureMode? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-UITestFixture"),
              arguments.indices.contains(index + 1) else { return nil }
        return UITestFixtureMode(rawValue: arguments[index + 1])
    }
}

/// 夹具模式的静默通知器：不申请权限、不投递（冲扫本身照常跑）。
struct SilentDevelopNotifier: DevelopNotifying {
    func requestPermissionIfNeeded() async {}
    func notify(_ completion: DevelopCompletion) async {}
}

enum UITestFixture {

    /// 建库前调用：夹具模式清空生产数据目录（仅 DEBUG，真机 Release 无此路径）。
    static func resetStoreDirectoriesIfRequested() {
        // G2 预览/走查同样要求确定性起点（克隆模拟器可能继承底座机的残留数据）
        guard UITestFixtureMode.current != nil || G2PreviewMode.current != nil else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["rolls", "photos", "imports"] {
            try? FileManager.default.removeItem(at: docs.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// 建库后调用：seeded 模式写入确定性种子（直接写库，不经 @MainActor 会话层）。
    static func seedIfRequested(rollStore: RollStore, photoStore: PhotoStore) {
        switch UITestFixtureMode.current {
        case .seeded:
            RollLibrarySeed.seedUITestFixture(rollStore: rollStore, photoStore: photoStore)
        case .twinRoll:
            RollLibrarySeed.seedTwinRollFixture(rollStore: rollStore, photoStore: photoStore)
        case .shelfPaging:
            RollLibrarySeed.seedShelfPaging(rollStore: rollStore)
        default:
            break
        }
    }

    /// 建库前调用：normalSeed 模式清空普通照片库（normal-captures）后写入 3 张
    /// 确定性合成原片（SyntheticCapture 渐变片，内容与卷种子同源），供图库
    /// 照片页的浏览 / 长按选片 / 详情删除走查使用。App 的 NormalPhotoLibrary
    /// 在种子写入之后才构造，启动即可读到。
    static func seedNormalPhotosIfRequested() {
        guard UITestFixtureMode.current == .normalSeed else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = docs.appendingPathComponent("normal-captures", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        do {
            let store = try PhotoStore(directory: directory)
            for index in 0..<3 {
                let data = try SyntheticCapture.makeHEIF(index: index)
                _ = try store.savePhoto(
                    data: data, orientation: 1,
                    width: Int32(SyntheticCapture.width), height: Int32(SyntheticCapture.height))
            }
        } catch {
            print("[UITestFixture] normal photo seed failed: \(error)")
        }
    }
}
#endif
