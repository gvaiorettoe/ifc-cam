//
//  PhotoGeotag.swift
//  IFC Cam
//
//  拍摄位置写入照片 EXIF（决策 #22 足迹 / #21 导出默认去精确位置的另一面：
//  App 内原图可带位置，导出到系统相册时不带——导出路径从来不设 location）。
//  只做元数据合并，像素字节不改动（CGImageDestination 从 source 直拷图像）。
//  nonisolated：纯数据与 ImageIO 调用，可在任意队列执行。
//

import Foundation
import ImageIO

enum PhotoGeotagError: Error, Equatable {
    case unreadableImage
    case destinationFailed
}

nonisolated enum PhotoGeotag {

    /// 组装 EXIF GPS 字典（纬度/经度正负 → N/S/E/W 参照；时间取 UTC 日期+时刻）。
    static func gpsMetadata(for fix: LocationFix) -> [String: Any] {
        var gps: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(fix.latitude),
            kCGImagePropertyGPSLatitudeRef as String: fix.latitude >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude as String: abs(fix.longitude),
            kCGImagePropertyGPSLongitudeRef as String: fix.longitude >= 0 ? "E" : "W"
        ]
        if let altitude = fix.altitude {
            gps[kCGImagePropertyGPSAltitude as String] = abs(altitude)
            gps[kCGImagePropertyGPSAltitudeRef as String] = altitude >= 0 ? 0 : 1
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fix.timestamp)
        gps[kCGImagePropertyGPSDateStamp as String] = String(
            format: "%04d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        gps[kCGImagePropertyGPSTimeStamp as String] = String(
            format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return gps
    }

    /// 把 GPS 元数据合并进图片数据（像素直拷不改），返回新数据。
    static func embedding(_ gps: [String: Any], in imageData: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source) else {
            throw PhotoGeotagError.unreadableImage
        }
        var metadata = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        metadata[kCGImagePropertyGPSDictionary as String] = gps
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            throw PhotoGeotagError.destinationFailed
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PhotoGeotagError.destinationFailed
        }
        return output as Data
    }

    /// 读回图片数据中的 GPS 字典（对账与测试用）。
    static func gpsDictionary(in imageData: Data) -> [String: Any]? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return nil }
        return properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
    }

    /// 导出边界剥离位置（W6 / 决策 #21）：重编码时只写剥离后的元数据，摘掉 GPS 字典
    /// （含坐标/海拔/时间戳）；像素内容不变（解码→原样重编码），存储原图永不动。
    /// 实现注记：AddImageFromSource 的 metadata 只做合并摘不掉源 GPS；
    /// CopyImageSource+MergeMetadata=false 在 HEIF 上不可用——故走解码重编码路径。
    static func strippingLocation(from imageData: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var metadata = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        metadata.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
