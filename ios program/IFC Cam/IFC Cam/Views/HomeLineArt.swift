import SwiftUI

enum HomeLineArtKind {
    case normalMode
    case filmMode
    case album
    case shelf
    case settings

    var canvasSize: CGSize {
        switch self {
        case .normalMode, .filmMode:
            CGSize(width: 146, height: 108)
        case .album, .shelf, .settings:
            CGSize(width: 24, height: 24)
        }
    }

    var strokeWidth: CGFloat {
        switch self {
        case .normalMode, .filmMode: 1.25
        case .album, .shelf: 1.7
        case .settings: 1.45
        }
    }
}

struct HomeLineArt: Shape {
    let kind: HomeLineArtKind

    func path(in rect: CGRect) -> Path {
        let canvas = kind.canvasSize
        let scale = min(rect.width / canvas.width, rect.height / canvas.height)
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: rect.midX - canvas.width * scale / 2,
            ty: rect.midY - canvas.height * scale / 2
        )
        return sourcePath.applying(transform)
    }

    private var sourcePath: Path {
        switch kind {
        case .normalMode: normalModePath
        case .filmMode: filmModePath
        case .album: albumPath
        case .shelf: shelfPath
        case .settings: settingsPath
        }
    }

    private var normalModePath: Path {
        var path = Path()
        path.addPath(lines([(22, 31), (22, 18), (38, 18)]))
        path.addPath(lines([(101, 18), (117, 18), (117, 31)]))
        path.addPath(lines([(22, 76), (22, 89), (38, 89)]))
        path.addPath(lines([(101, 89), (117, 89), (117, 76)]))
        path.addPath(lines([(35, 53), (104, 53)]))
        path.addPath(lines([(69.5, 26), (69.5, 80)]))
        path.addPath(circle(x: 69.5, y: 53, radius: 14))
        path.addPath(lines([(105, 38), (114, 29)]))
        path.addPath(lines([(109, 46), (121, 43)]))
        return path
    }

    private var filmModePath: Path {
        var path = Path()
        path.addPath(circle(x: 44, y: 53, radius: 24))
        path.addPath(circle(x: 44, y: 53, radius: 8))
        path.move(to: CGPoint(x: 67, y: 41))
        path.addCurve(
            to: CGPoint(x: 119, y: 41),
            control1: CGPoint(x: 84, y: 36),
            control2: CGPoint(x: 100, y: 37)
        )
        path.addLine(to: CGPoint(x: 119, y: 73))
        path.addCurve(
            to: CGPoint(x: 67, y: 73),
            control1: CGPoint(x: 99, y: 69),
            control2: CGPoint(x: 82, y: 68)
        )
        path.addPath(lines([(78, 40), (78, 74)]))
        path.addPath(lines([(108, 40), (108, 74)]))
        path.addPath(lines([(79, 49), (107, 49)]))
        path.addPath(lines([(79, 65), (107, 65)]))
        for x in [CGFloat(83), 93, 103] {
            path.addPath(lines([(x, 46), (x, 49)]))
            path.addPath(lines([(x, 65), (x, 68)]))
        }
        return path
    }

    private var albumPath: Path {
        var path = Path(roundedRect: CGRect(x: 3, y: 3, width: 18, height: 18), cornerRadius: 3)
        path.addPath(circle(x: 9, y: 9, radius: 1.5))
        path.addPath(lines([(4, 18), (9, 13), (12, 16), (15, 12), (20, 18)]))
        return path
    }

    private var shelfPath: Path {
        var path = Path()
        path.addPath(lines([(3, 19), (21, 19)]))
        path.addPath(lines([(5, 4), (5, 18)]))
        path.addPath(lines([(19, 4), (19, 18)]))
        path.addPath(lines([(7, 7), (17, 7)]))
        path.addPath(lines([(7, 14), (17, 14)]))
        path.addPath(Path(roundedRect: CGRect(x: 8, y: 8, width: 3, height: 6), cornerRadius: 0.7))
        path.addPath(Path(roundedRect: CGRect(x: 13, y: 8, width: 3, height: 6), cornerRadius: 0.7))
        return path
    }

    private var settingsPath: Path {
        var path = lines([
            (10, 2.75), (14, 2.75), (14.55, 4.91), (16.11, 5.56),
            (18.02, 4.41), (20.85, 7.24), (19.7, 9.15), (20.35, 10.71),
            (22.5, 11), (22.5, 13), (20.34, 13.55), (19.69, 15.11),
            (20.84, 17.02), (18.01, 19.85), (16.1, 18.7), (14.54, 19.35),
            (14, 21.5), (10, 21.5), (9.45, 19.34), (7.89, 18.69),
            (5.98, 19.84), (3.15, 17.01), (4.3, 15.1), (3.65, 13.54),
            (1.5, 13), (1.5, 11), (3.66, 10.45), (4.31, 8.89),
            (3.16, 6.98), (5.99, 4.15), (7.9, 5.3), (9.46, 4.65),
        ], closes: true)
        path.addPath(circle(x: 12, y: 12, radius: 3))
        return path
    }

    private func circle(x: CGFloat, y: CGFloat, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private func lines(_ points: [(CGFloat, CGFloat)], closes: Bool = false) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.0, y: first.1))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.0, y: point.1))
        }
        if closes { path.closeSubpath() }
        return path
    }
}

struct HomeLineArtView: View {
    let kind: HomeLineArtKind
    let size: CGSize

    var body: some View {
        let scale = min(size.width / kind.canvasSize.width, size.height / kind.canvasSize.height)
        HomeLineArt(kind: kind)
            .stroke(style: StrokeStyle(
                lineWidth: kind.strokeWidth * scale,
                lineCap: .round,
                lineJoin: .round
            ))
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
