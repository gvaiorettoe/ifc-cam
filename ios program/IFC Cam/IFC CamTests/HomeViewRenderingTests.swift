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
        let store = MockRollStore()
        store.loadFilm(stock, format: .full)
        try renderAndAttach(
            name: "home-long-roll-390",
            width: 390,
            language: "zh-Hans",
            scheme: .light,
            store: store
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

    private func renderAndAttach(
        name: String,
        width: Int,
        height: Int = 844,
        language: String,
        scheme: ColorScheme,
        dynamicTypeSize: DynamicTypeSize = .large,
        store: MockRollStore? = nil
    ) throws {
        let content = NavigationStack {
            HomeView()
        }
            .environment(store ?? .preview)
            .environment(AppSettings())
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize)

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let controller = UIHostingController(rootView: content)
        controller.view.frame = bounds
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        window.layoutIfNeeded()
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
