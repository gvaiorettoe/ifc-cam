//
//  TripBooklet.swift
//  IFC Cam
//
//  旅行小册（待办 D8：排版叙事输出）：
//  - 纯排版模型 TripBookletLayout：封面（旅行名 + 日期区间 + 地点行）
//    + 按日历日分组的叙事页（每页最多 photosPerPage 张，不跨日混排，
//    单日超页按序续页），全部纯函数可单测；
//  - TripBookletRenderer：排版模型 → 多页 PDF（UIGraphicsPDFRenderer），
//    照片按拍摄时间叙事铺排，页脚标页码——可分享、可打印。
//
//  排版与渲染分离：分页/分组规则在模拟器单测钉死，渲染只做绘制。
//

import Foundation
import UIKit

// MARK: - 排版模型（纯函数）

/// 一天的照片组（输入已按日历日分好）。
struct TripDayGroup: Equatable, Sendable {
    let dateLabel: String
    let placeLabel: String?
    let photoIDs: [String]
}

enum BookletPage: Equatable, Sendable {
    /// 封面：旅行名、日期区间行、地点行（前几处地点名拼合）。
    case cover(title: String, dateRange: String, placeLine: String?)
    /// 叙事页：日期标 + 地点标 + 本页照片（≤ photosPerPage 张，来自同一天）。
    case day(dateLabel: String, placeLabel: String?, photoIDs: [String], pageIndex: Int, pageCount: Int)
}

nonisolated enum TripBookletLayout {
    static let photosPerPage = 4

    /// 组装整册页序：封面 + 逐日叙事页。dayGroups 须已按日期升序。
    static func pages(tripName: String,
                      dateRange: String,
                      dayGroups: [TripDayGroup]) -> [BookletPage] {
        // 地点行：按出现顺序取前 3 个不同地点名
        var places: [String] = []
        for group in dayGroups {
            if let place = group.placeLabel, !place.isEmpty, !places.contains(place) {
                places.append(place)
            }
            if places.count == 3 { break }
        }
        var result: [BookletPage] = [
            .cover(title: tripName,
                   dateRange: dateRange,
                   placeLine: places.isEmpty ? nil : places.joined(separator: " · "))
        ]
        for group in dayGroups where !group.photoIDs.isEmpty {
            let chunks = stride(from: 0, to: group.photoIDs.count, by: photosPerPage).map {
                Array(group.photoIDs[$0..<min($0 + photosPerPage, group.photoIDs.count)])
            }
            for (index, chunk) in chunks.enumerated() {
                result.append(.day(
                    dateLabel: group.dateLabel,
                    placeLabel: group.placeLabel,
                    photoIDs: chunk,
                    pageIndex: index + 1,
                    pageCount: chunks.count
                ))
            }
        }
        return result
    }

    /// 照片按日历日分组（拍摄时间升序；地点名取当日第一条非空缓存名）。
    /// 拍摄时间口径（W6）：takenAt 优先，无则落库时间 createdAt。
    static func dayGroups(for photos: [PhotoRecord],
                          dateLabel: (Date) -> String) -> [TripDayGroup] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func taken(_ photo: PhotoRecord) -> Date { photo.takenAt ?? photo.createdAt }
        let sorted = photos.sorted { taken($0) < taken($1) }
        var groups: [TripDayGroup] = []
        for photo in sorted {
            let day = calendar.startOfDay(for: taken(photo))
            let label = dateLabel(day)
            if let last = groups.last, last.dateLabel == label {
                let place = last.placeLabel ?? photo.locationName
                groups[groups.count - 1] = TripDayGroup(
                    dateLabel: label,
                    placeLabel: place,
                    photoIDs: last.photoIDs + [photo.id]
                )
            } else {
                groups.append(TripDayGroup(
                    dateLabel: label,
                    placeLabel: photo.locationName,
                    photoIDs: [photo.id]
                ))
            }
        }
        return groups
    }
}

// MARK: - PDF 渲染

enum TripBookletError: Error, Equatable {
    case noPages
}

/// 排版模型 → 多页 PDF。绘制参数集中，五语言文案由调用方备好（纯字符串进模型）。
nonisolated enum TripBookletRenderer {

    /// A4 竖版（595.2 × 841.8 pt）。
    static let pageSize = CGSize(width: 595.2, height: 841.8)
    static let margin: CGFloat = 48

    /// 渲染整册 PDF 到 outputURL；loadImage 按 photoID 取图（store 在调用方）。
    static func render(pages: [BookletPage],
                       footer: (Int, Int) -> String,
                       loadImage: (String) -> UIImage?,
                       to outputURL: URL) throws {
        guard !pages.isEmpty else { throw TripBookletError.noPages }
        try? FileManager.default.removeItem(at: outputURL)
        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize),
                                             format: format)
        let data = renderer.pdfData { context in
            for (index, page) in pages.enumerated() {
                context.beginPage()
                switch page {
                case .cover(let title, let dateRange, let placeLine):
                    drawCover(title: title, dateRange: dateRange, placeLine: placeLine)
                case .day(let dateLabel, let placeLabel, let photoIDs, let pageIndex, let pageCount):
                    drawDayPage(dateLabel: dateLabel, placeLabel: placeLabel,
                                photoIDs: photoIDs, pageIndex: pageIndex, pageCount: pageCount,
                                loadImage: loadImage)
                }
                drawFooter(footer(index + 1, pages.count))
            }
        }
        try data.write(to: outputURL, options: .atomic)
    }

    // MARK: - 绘制（排版参数集中在此，便于五语言复核字号）

    private static func drawCover(title: String, dateRange: String, placeLine: String?) {
        let width = pageSize.width - margin * 2
        let titleFont = UIFont.systemFont(ofSize: 34, weight: .bold)
        let bodyFont = UIFont.systemFont(ofSize: 16, weight: .regular)
        let titleRect = CGRect(x: margin, y: pageSize.height * 0.34, width: width, height: 60)
        title.draw(in: titleRect, withAttributes: [
            .font: titleFont,
            .foregroundColor: UIColor.label
        ])
        let dateRect = CGRect(x: margin, y: titleRect.maxY + 16, width: width, height: 24)
        dateRange.draw(in: dateRect, withAttributes: [
            .font: bodyFont,
            .foregroundColor: UIColor.secondaryLabel
        ])
        if let placeLine {
            let placeRect = CGRect(x: margin, y: dateRect.maxY + 8, width: width, height: 24)
            placeLine.draw(in: placeRect, withAttributes: [
                .font: bodyFont,
                .foregroundColor: UIColor.secondaryLabel
            ])
        }
        // 封面分隔线
        let line = UIBezierPath()
        line.move(to: CGPoint(x: margin, y: titleRect.minY - 20))
        line.addLine(to: CGPoint(x: pageSize.width - margin, y: titleRect.minY - 20))
        UIColor.separator.setStroke()
        line.lineWidth = 1
        line.stroke()
    }

    private static func drawDayPage(dateLabel: String, placeLabel: String?,
                                    photoIDs: [String], pageIndex: Int, pageCount: Int,
                                    loadImage: (String) -> UIImage?) {
        let width = pageSize.width - margin * 2
        let titleFont = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let bodyFont = UIFont.systemFont(ofSize: 12, weight: .regular)
        var header = dateLabel
        if pageCount > 1 { header += "（\(pageIndex)/\(pageCount)）" }
        header.draw(in: CGRect(x: margin, y: margin, width: width, height: 28),
                    withAttributes: [.font: titleFont, .foregroundColor: UIColor.label])
        var top = margin + 34
        if let placeLabel, !placeLabel.isEmpty {
            placeLabel.draw(in: CGRect(x: margin, y: top, width: width, height: 18),
                            withAttributes: [.font: bodyFont, .foregroundColor: UIColor.secondaryLabel])
            top += 22
        }

        // 2×2 网格：每格方图，按页内顺序铺排
        let columns = 2
        let spacing: CGFloat = 12
        let cell = (width - spacing) / 2
        for (index, photoID) in photoIDs.enumerated() {
            let row = index / columns
            let column = index % columns
            let origin = CGPoint(
                x: margin + CGFloat(column) * (cell + spacing),
                y: top + CGFloat(row) * (cell + spacing)
            )
            let rect = CGRect(origin: origin, size: CGSize(width: cell, height: cell))
            if let image = loadImage(photoID) {
                drawAspectFill(image: image, in: rect)
            } else {
                UIColor.tertiarySystemFill.setFill()
                UIBezierPath(rect: rect).fill()
            }
        }
    }

    private static func drawAspectFill(image: UIImage, in rect: CGRect) {
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        UIGraphicsGetCurrentContext()?.saveGState()
        UIGraphicsGetCurrentContext()?.clip(to: rect)
        image.draw(in: CGRect(origin: origin, size: size))
        UIGraphicsGetCurrentContext()?.restoreGState()
    }

    private static func drawFooter(_ text: String) {
        let font = UIFont.systemFont(ofSize: 10, weight: .regular)
        let rect = CGRect(x: margin, y: pageSize.height - margin + 12,
                          width: pageSize.width - margin * 2, height: 16)
        (text as NSString).draw(in: rect, withAttributes: [
            .font: font,
            .foregroundColor: UIColor.tertiaryLabel,
            .paragraphStyle: {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                return style
            }()
        ])
    }
}
