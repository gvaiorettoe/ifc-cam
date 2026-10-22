import SQLite3
import SwiftUI
import XCTest
@testable import IFC_Cam

@MainActor
final class HomeViewRenderingTests: XCTestCase {
    func testLanguageThemeAndWidthMatrix() throws {
        for width in [320, 375, 390, 430] {
            for language in ["zh-Hans", "zh-Hant", "en", "ja", "ko"] {
                for (theme, scheme) in [("cream", ColorScheme.light), ("darkroom", .dark)] {
                    try autoreleasepool {
                        try renderAndAttach(
                            name: "home-\(language)-\(theme)-\(width)",
                            width: width,
                            language: language,
                            scheme: scheme
                        )
                    }
                }
            }
        }
    }

    func testLongRollNameAndLargeType() throws {
        let longName = "暖色 400 · 冬日海边人像纪念长卷"
        let stock = FilmStock(
            id: "qa-long-roll",
            displayName: longName,
            iso: 400,
            descriptionKey: "stock.nuanyang400.desc",
            hue: 0.07
        )
        let library = RollLibrary.fallback()
        _ = try library.loadFilm(stock, format: .full)
        try renderAndAttach(
            name: "home-long-roll-390",
            width: 390,
            language: "zh-Hans",
            scheme: .light,
            rollLibrary: library
        )
        try renderAndAttach(
            name: "home-large-type-ja-320",
            width: 320,
            height: 1200,
            language: "ja",
            scheme: .dark,
            dynamicTypeSize: .accessibility2
        )
    }

    /// 有昨日照片时：首页回忆卡显示封面与日期，回忆列表出组卡。
    /// 照片日期经 SQLite 回填到昨天（Web 基线：今天的照片不进回忆）。
    func testMemoryCardAndMemoriesListWithCover() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-home-memory-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let library = NormalPhotoLibrary(directory: directory)
        var records: [PhotoRecord] = []
        for index in [1, 2] {
            let captured = CapturedPhoto(
                data: try TestImageFactory.makeHEIF(index: index),
                orientation: 1,
                width: Int32(TestImageFactory.width),
                height: Int32(TestImageFactory.height)
            )
            records.append(try await library.save(captured, filmSimID: nil))
        }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: startOfToday))
        for (offset, record) in zip([9, 21], records) {
            let date = try XCTUnwrap(calendar.date(byAdding: .hour, value: offset, to: yesterday))
            try backdate(directory: directory, photoID: record.id, to: date)
        }

        let reopened = NormalPhotoLibrary(directory: directory)
        XCTAssertEqual(MemoryGrouper.groups(from: reopened.photos).count, 1)
        // 预热渲染缓存并等 SwiftUI 异步贴图，避免截到占位符。
        for record in reopened.photos {
            _ = try await reopened.renderedImageData(for: record, maxPixelSize: 360)
            _ = try await reopened.renderedImageData(for: record, maxPixelSize: 720)
            _ = try await reopened.renderedImageData(for: record, maxPixelSize: 1200)
        }
        try await Task.sleep(nanoseconds: 700_000_000)

        // 回忆详情：同组翻页，并渲染一条已持久化的文字/贴图记录。
        let groupID = try XCTUnwrap(MemoryGrouper.groups(from: reopened.photos).first?.id)
        let coverID = try XCTUnwrap(MemoryGrouper.groups(from: reopened.photos).first?.photos.first?.id)
        _ = try await reopened.addMemoryEntry(
            to: coverID,
            memoryID: groupID,
            text: "海边的风很轻",
            stickers: ["🌊", "🎞️"]
        )
        // 回忆六件套后详情走 MemoryCenter 持久化记录：先物化候选再渲染
        let memoryCenter = MemoryCenter(library: reopened)
        memoryCenter.refresh()
        let list = NavigationStack {
            MemoriesView()
        }
        .environment(reopened)
        .environment(memoryCenter)
        .environment(AppSettings())
        let detail = NavigationStack {
            MemoryDetailView(groupID: groupID)
        }
        .environment(reopened)
        .environment(memoryCenter)
        .environment(AppSettings())

        for language in ["zh-Hans", "zh-Hant", "en", "ja", "ko"] {
            for (theme, scheme) in [("cream", ColorScheme.light), ("darkroom", .dark)] {
                try autoreleasepool {
                    try renderAndAttach(
                        name: "home-memory-card-\(language)-\(theme)-390",
                        width: 390,
                        language: language,
                        scheme: scheme,
                        library: reopened
                    )
                }
                try autoreleasepool {
                    try renderContentAndAttach(
                        name: "memories-list-\(language)-\(theme)-390",
                        width: 390,
                        language: language,
                        scheme: scheme,
                        content: list
                    )
                }
                try autoreleasepool {
                    try renderContentAndAttach(
                        name: "memory-detail-\(language)-\(theme)-390",
                        width: 390,
                        height: 1400,
                        language: language,
                        scheme: scheme,
                        content: detail,
                        settle: 0.3
                    )
                }
            }
        }
    }

    /// 把某张照片的 createdAt 回填为指定时间（GRDB .datetime 列为 UTC 文本）。
    private func backdate(directory: URL, photoID: String, to date: Date) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let value = formatter.string(from: date)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("photos.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = "UPDATE photos SET createdAt = '\(value)' WHERE id = '\(photoID)'"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func emptyLibrary() -> NormalPhotoLibrary {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-home-render-empty", isDirectory: true)
        return NormalPhotoLibrary(directory: directory)
    }

    /// 空卷库（本测试类实例级复用；临时目录，不触生产数据）。
    private lazy var emptyRollLibrary = RollLibrary.fallback()

    private func renderAndAttach(
        name: String,
        width: Int,
        height: Int = 844,
        language: String,
        scheme: ColorScheme,
        dynamicTypeSize: DynamicTypeSize = .large,
        rollLibrary: RollLibrary? = nil,
        library: NormalPhotoLibrary? = nil
    ) throws {
        let content = NavigationStack {
            HomeView()
        }
            .environment(rollLibrary ?? emptyRollLibrary)
            .environment(library ?? emptyLibrary())
            .environment(AppSettings())
        try renderContentAndAttach(
            name: name,
            width: width,
            height: height,
            language: language,
            scheme: scheme,
            dynamicTypeSize: dynamicTypeSize,
            content: content
        )
    }

    private func renderContentAndAttach<Content: View>(
        name: String,
        width: Int,
        height: Int = 844,
        language: String,
        scheme: ColorScheme,
        dynamicTypeSize: DynamicTypeSize = .large,
        content: Content,
        settle: TimeInterval = 0
    ) throws {
        let root = content
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize)

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let controller = UIHostingController(rootView: root)
        controller.view.frame = bounds
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        window.layoutIfNeeded()
        if settle > 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(settle))
        }
        defer {
            window.rootViewController = nil
            window.isHidden = true
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let image = renderer.image { _ in
            XCTAssertTrue(controller.view.drawHierarchy(in: bounds, afterScreenUpdates: true))
        }
        XCTAssertEqual(Int(image.size.width), width)
        XCTAssertEqual(Int(image.size.height), height)
        let data = try XCTUnwrap(image.pngData())
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
