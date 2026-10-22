//
//  MemoryClusterer.swift
//  IFC Cam
//
//  回忆聚类与精选（回忆六件套 ④⑤；行为基线 Web app/api/memories.py，不搬代码）：
//
//  ④ 聚类改 Union-Find：两两相似判定（时间窗 + 地点规则 + 视觉签名，阈值同 Web
//     _automatic_moments/_similar），对所有满足谓词的对做并查集合并——
//     输入顺序打乱，簇划分与代表帧完全不变（修贪心种子的顺序依赖）。
//     簇代表帧按质量分：contrast/edges/exposure 三指标加权（口径同 Web _quality_for_path：
//     灰度缩略的 stddev 对比度、边缘响应、曝光居中），决胜再按拍摄时间、id——全确定。
//  ⑤ 收藏加成比例制：HighlightRanker.score = quality × (1 + favoriteBoost·isFavorite)，
//     加成有界（默认 +25%）；爱心是时刻信号不是画质，一票永不超过质量分上限。
//     数据钩子：favorites 为照片 id 集合（App 内尚无照片收藏 UI——引擎预留，见任务汇报）。
//
//  nonisolated 纯计算；图像经 CGImageSource 降采样读缩略，绝不读全分辨率。
//

import Foundation
import ImageIO

// MARK: - 视觉签名（dHash + 均值色，口径同 Web _visual_signature）

/// 8×8 差值哈希 + 均值色（元组非 Equatable，手动实现）。
struct VisualSignature: Equatable, Sendable {
    /// 8×8 差值哈希（9×8 灰度逐行相邻比较）。
    let dhash: UInt64
    /// 8×8 均值色（RGB，0...1）。
    let meanColor: (Float, Float, Float)

    static func == (lhs: VisualSignature, rhs: VisualSignature) -> Bool {
        lhs.dhash == rhs.dhash
            && lhs.meanColor.0 == rhs.meanColor.0
            && lhs.meanColor.1 == rhs.meanColor.1
            && lhs.meanColor.2 == rhs.meanColor.2
    }

    /// 从图片字节生成签名（缩略读取；坏图 nil）。
    static func make(from data: Data) -> VisualSignature? {
        guard let graySource = CGImageSourceCreateWithData(data as CFData, nil),
              let gray = CGImageSourceCreateThumbnailAtIndex(graySource, 0, [
                kCGImageSourceThumbnailMaxPixelSize: 9,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        // 9×8 灰度网格（dHash 需横向 9 列）；均值色用同一缩略的 RGB 读数
        guard let grayPixels = raster(gray, width: 9, height: 8, grayscale: true) else { return nil }
        var dhash: UInt64 = 0
        for row in 0..<8 {
            for col in 0..<8 {
                if grayPixels[row * 9 + col] > grayPixels[row * 9 + col + 1] {
                    dhash |= 1 << (row * 8 + col)
                }
            }
        }
        guard let color = CGImageSourceCreateThumbnailAtIndex(
            CGImageSourceCreateWithData(data as CFData, nil)!, 0, [
                kCGImageSourceThumbnailMaxPixelSize: 8,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary),
              let rgb = raster(color, width: 8, height: 8, grayscale: false) else { return nil }
        var mean: (Float, Float, Float) = (0, 0, 0)
        for p in 0..<64 {
            mean.0 += Float(rgb[p * 3]) / 255
            mean.1 += Float(rgb[p * 3 + 1]) / 255
            mean.2 += Float(rgb[p * 3 + 2]) / 255
        }
        return VisualSignature(dhash: dhash,
                               meanColor: (mean.0 / 64, mean.1 / 64, mean.2 / 64))
    }

    /// 相似判定（阈值与 Web _similar 一致）。
    static func similar(_ a: VisualSignature?, _ b: VisualSignature?) -> Bool {
        guard let a, let b else { return false }
        let shapeDistance = (a.dhash ^ b.dhash).nonzeroBitCount
        let colorDistance = sqrt(
            pow(a.meanColor.0 - b.meanColor.0, 2)
            + pow(a.meanColor.1 - b.meanColor.1, 2)
            + pow(a.meanColor.2 - b.meanColor.2, 2)
        )
        return (shapeDistance <= 18 && colorDistance <= 0.28)
            || (shapeDistance <= 8 && colorDistance <= 0.40)
    }

    /// 把缩略 CGImage 读成字节网格（grayscale=true 读亮度单通道，否则 RGB 交错）。
    private static func raster(_ image: CGImage, width: Int, height: Int, grayscale: Bool) -> [UInt8]? {
        let channels = grayscale ? 1 : 3
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if !grayscale {
            var rgb = [UInt8](repeating: 0, count: width * height * 3)
            for p in 0..<(width * height) {
                rgb[p * 3] = rgba[p * 4]
                rgb[p * 3 + 1] = rgba[p * 4 + 1]
                rgb[p * 3 + 2] = rgba[p * 4 + 2]
            }
            return rgb
        }
        var gray = [UInt8](repeating: 0, count: width * height)
        for p in 0..<(width * height) {
            gray[p] = rgba[p * 4]  // sRGB 上下文灰度近似取 R（签名只要求稳定，不要求感知精度）
        }
        return gray
    }
}

// MARK: - 质量分（口径同 Web _quality_for_path：对比度/边缘/曝光居中）

enum QualityScore {
    /// 0...1 质量估计（不宣称审美判断）：0.45×对比度 + 0.40×边缘 + 0.15×曝光居中。
    /// 输入为缩略灰度网格（160 像素上限由调用方保证）。
    static func score(grayPixels: [UInt8], width: Int, height: Int) -> Double {
        guard width > 1, height > 1, grayPixels.count == width * height else { return 0 }
        let count = Double(grayPixels.count)
        let meanV = grayPixels.map(Double.init).reduce(0, +) / count
        let variance = grayPixels.map { (Double($0) - meanV) * (Double($0) - meanV) }.reduce(0, +) / count
        let contrast = min(1.0, sqrt(variance) / 55)
        // 边缘响应：相邻横向差分的标准差（FIND_EDGES 的轻量等价）
        var edges: [Double] = []
        edges.reserveCapacity(grayPixels.count)
        for y in 0..<height {
            for x in 0..<(width - 1) {
                edges.append(abs(Double(grayPixels[y * width + x]) - Double(grayPixels[y * width + x + 1])))
            }
        }
        let edgeMean = edges.reduce(0, +) / Double(edges.count)
        let edgeVar = edges.map { ($0 - edgeMean) * ($0 - edgeMean) }.reduce(0, +) / Double(edges.count)
        let edgeScore = min(1.0, sqrt(edgeVar) / 32)
        let exposure = max(0.0, 1.0 - abs(meanV - 128) / 128)
        return 0.45 * contrast + 0.40 * edgeScore + 0.15 * exposure
    }

    /// 从图片字节估计质量分（160px 灰度缩略）。
    static func score(data: Data) -> Double {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
              ] as CFDictionary) else { return 0 }
        let width = min(thumb.width, 160)
        let height = min(thumb.height, 160)
        guard width > 1, height > 1 else { return 0 }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return 0 }
        context.draw(thumb, in: CGRect(x: 0, y: 0, width: width, height: height))
        let gray = (0..<(width * height)).map { rgba[$0 * 4] }
        return score(grayPixels: gray, width: width, height: height)
    }
}

// MARK: - ⑤ 精选排名：收藏比例制加成

enum HighlightRanker {
    /// 收藏加成上限（比例制：quality × (1+boost)，默认 +25%——永不超过该帽）。
    static let favoriteBoostCap = 0.25

    /// 排名分：quality 为主，收藏仅按比例加成；无质量（0 分）的收藏项不得凭空排名靠前。
    static func score(quality: Double, isFavorite: Bool, boostCap: Double = favoriteBoostCap) -> Double {
        let boost = min(max(boostCap, 0), favoriteBoostCap)
        return quality * (1 + (isFavorite ? boost : 0))
    }
}

// MARK: - ④ Union-Find 聚类

/// 聚类输入（签名由调用方预算好；图像读取集中可控）。
struct ClusterPhoto: Equatable, Sendable {
    let id: String
    let takenAt: Date
    let latitude: Double?
    let longitude: Double?
    let locationName: String?
    let signature: VisualSignature?
    let quality: Double
}

/// 一个时刻簇：代表帧按质量分（决胜拍摄新→旧、id 字典序——全确定）。
struct MomentCluster: Equatable, Sendable {
    /// 稳定 ID："moment:<代表帧 id>"。
    let id: String
    let photoIDs: [String]
    let representativeID: String
}

enum MemoryClusterer {

    /// Union-Find 时刻聚类：两两谓词（时间窗 + 地点规则 + 视觉相似）全部并查；
    /// 输入顺序无关（置换不变性由测试断言）。输出簇按代表帧 id 字典序，成员按时间新→旧。
    static func cluster(_ photos: [ClusterPhoto]) -> [MomentCluster] {
        let sorted = photos.sorted { ($0.takenAt, $0.id) < ($1.takenAt, $1.id) }
        var parent = Dictionary(uniqueKeysWithValues: sorted.map { ($0.id, $0.id) })

        func find(_ id: String) -> String {
            var root = id
            while parent[root] != root { root = parent[root]! }
            var cur = id
            while parent[cur] != root {
                let next = parent[cur]!
                parent[cur] = root
                cur = next
            }
            return root
        }
        func union(_ a: String, _ b: String) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }

        for i in 0..<sorted.count {
            for j in (i + 1)..<sorted.count {
                if pairSimilar(sorted[i], sorted[j]) {
                    union(sorted[i].id, sorted[j].id)
                }
            }
        }

        var groups: [String: [ClusterPhoto]] = [:]
        for photo in sorted {
            groups[find(photo.id), default: []].append(photo)
        }

        return groups.values
            .filter { $0.count >= 2 }
            .map { members in
                // 代表帧：质量分最高；决胜拍摄新→旧、id 字典序
                let representative = members.max {
                    ($0.quality, $0.takenAt.timeIntervalSince1970, $0.id)
                        < ($1.quality, $1.takenAt.timeIntervalSince1970, $1.id)
                }!
                let ordered = members.sorted { ($0.takenAt, $0.id) > ($1.takenAt, $1.id) }
                return MomentCluster(
                    id: "moment:\(representative.id)",
                    photoIDs: ordered.map(\.id),
                    representativeID: representative.id
                )
            }
            .sorted { $0.id < $1.id }
    }

    /// 两两相似谓词（与 Web _automatic_moments 同口径）：
    /// 双方都命名且不同地 → 不相似；同地时间窗 7 天、否则 48 小时；再要求视觉签名相似。
    private static func pairSimilar(_ a: ClusterPhoto, _ b: ClusterPhoto) -> Bool {
        let placeA = (a.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let placeB = (b.locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !placeA.isEmpty, !placeB.isEmpty, placeA != placeB { return false }
        let samePlace = !placeA.isEmpty && placeA == placeB
        let hours = abs(a.takenAt.timeIntervalSince(b.takenAt)) / 3600
        guard hours <= (samePlace ? 24 * 7 : 48) else { return false }
        return VisualSignature.similar(a.signature, b.signature)
    }
}
