//
//  FootprintTests.swift
//  IFC CamTests
//
//  地图足迹（决策 #22 / 2026-10-20 地点修订）：
//  ① GPS 元数据纯函数——象限参照（N/S/E/W）、海拔、UTC 时间戳
//  ② EXIF 合并——GPS 字典写进图片数据并可读回，像素尺寸不变
//  ③ 带位置保存——记录列落库、文件 GPS 可读回；photosWithLocation 只回带位置的
//  ④ 足迹库——地点名反解析缓存只调一次；无位置照片不进足迹
//  ⑤ LocationCenter——开关关闭/授权拒绝都只回 nil（不阻断拍摄）；正常取 fix
//

import Foundation
import ImageIO
import Testing
@testable import IFC_Cam

@Suite("地图足迹：定位、EXIF 与足迹点")
struct FootprintTests {

    private func makeStore() throws -> (root: URL, store: PhotoStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-footprint", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (root, try PhotoStore(directory: root.appendingPathComponent("photos", isDirectory: true)))
    }

    // MARK: - ① GPS 元数据纯函数

    @Test("GPS 元数据：象限参照、海拔与 UTC 时间戳")
    func gpsMetadata() {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)   // 2023-11-14T22:13:20Z
        let ne = PhotoGeotag.gpsMetadata(for: LocationFix(
            latitude: 31.2304, longitude: 121.4737, altitude: 12.5, timestamp: stamp))
        #expect(ne[kCGImagePropertyGPSLatitudeRef as String] as? String == "N")
        #expect(ne[kCGImagePropertyGPSLongitudeRef as String] as? String == "E")
        #expect(ne[kCGImagePropertyGPSLatitude as String] as? Double == 31.2304)
        #expect(ne[kCGImagePropertyGPSAltitude as String] as? Double == 12.5)
        #expect(ne[kCGImagePropertyGPSAltitudeRef as String] as? Int == 0)
        #expect(ne[kCGImagePropertyGPSDateStamp as String] as? String == "2023:11:14")
        #expect(ne[kCGImagePropertyGPSTimeStamp as String] as? String == "22:13:20")

        let sw = PhotoGeotag.gpsMetadata(for: LocationFix(
            latitude: -33.8688, longitude: -70.6693, altitude: -3, timestamp: stamp))
        #expect(sw[kCGImagePropertyGPSLatitudeRef as String] as? String == "S")
        #expect(sw[kCGImagePropertyGPSLongitudeRef as String] as? String == "W")
        #expect(sw[kCGImagePropertyGPSAltitudeRef as String] as? Int == 1)

        // 无海拔不出海拔键
        let flat = PhotoGeotag.gpsMetadata(for: LocationFix(
            latitude: 1, longitude: 1, altitude: nil, timestamp: stamp))
        #expect(flat[kCGImagePropertyGPSAltitude as String] == nil)
    }

    // MARK: - ② EXIF 合并

    @Test("EXIF 合并：GPS 写入并可读回，像素尺寸不变")
    func exifEmbedding() throws {
        let raw = try TestImageFactory.makeHEIF(index: 7)
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: 10,
                              timestamp: Date(timeIntervalSince1970: 1_700_000_000))
        let merged = try PhotoGeotag.embedding(PhotoGeotag.gpsMetadata(for: fix), in: raw)

        let gps = try #require(PhotoGeotag.gpsDictionary(in: merged))
        #expect(gps[kCGImagePropertyGPSLatitudeRef as String] as? String == "N")
        #expect((gps[kCGImagePropertyGPSLatitude as String] as? Double) == 31.23)

        // 原图无 GPS；合并后像素尺寸不变
        #expect(PhotoGeotag.gpsDictionary(in: raw) == nil)
        func pixelSize(_ data: Data) -> (Int, Int) {
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [String: Any]
            return (p[kCGImagePropertyPixelWidth as String] as? Int ?? 0,
                    p[kCGImagePropertyPixelHeight as String] as? Int ?? 0)
        }
        #expect(pixelSize(merged) == pixelSize(raw))
    }

    // MARK: - ③ 带位置保存

    @Test("带位置保存：记录列落库、文件 GPS 可读回；足迹查询只回带位置的")
    func saveWithLocation() throws {
        let (root, store) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: nil, timestamp: .now)

        let located = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 1), location: fix)
        _ = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 2))

        #expect(located.latitude == 31.23)
        #expect(located.longitude == 121.47)

        // 落盘文件内 GPS 可读回（EXIF 真写入）
        let data = try store.loadData(located)
        #expect(PhotoGeotag.gpsDictionary(in: data) != nil)

        // 查询只回带位置的
        let points = try store.photosWithLocation()
        #expect(points.map(\.id) == [located.id])
    }

    // MARK: - ④ 足迹库与反解析缓存

    private struct FakeGeocoder: Geocoding {
        let answer: String?
        let counter: CounterBox
        final class CounterBox: @unchecked Sendable {
            private(set) var calls = 0
            private let lock = NSLock()
            func increment() { lock.lock(); calls += 1; lock.unlock() }
        }
        func reverseGeocode(latitude: Double, longitude: Double) async -> String? {
            counter.increment()
            return answer
        }
    }

    @MainActor
    @Test("足迹库：地点名缓存只反解析一次；无位置照片不进足迹")
    func footprintLibraryGeocodeCache() async throws {
        let (root, store) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 3),
                                location: LocationFix(latitude: 31, longitude: 121, altitude: nil, timestamp: .now))
        _ = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 4),
                                location: LocationFix(latitude: 39.9, longitude: 116.4, altitude: nil, timestamp: .now))
        _ = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 5))   // 无位置

        let geocoder = FakeGeocoder(answer: "测试地名", counter: .init())
        let library = FootprintLibrary(photoStore: store, geocoder: geocoder)

        await library.reload()
        #expect(library.points.count == 2)
        #expect(library.points.allSatisfy { $0.placeName == "测试地名" })
        #expect(geocoder.counter.calls == 2)

        // 再 reload：名字已缓存进记录，不再反解析
        await library.reload()
        #expect(geocoder.counter.calls == 2)
        #expect(library.points.allSatisfy { $0.placeName == "测试地名" })
    }

    @MainActor
    @Test("地图只显示已冲扫胶片与普通照片，未冲扫原图保持隐藏")
    func undevelopedFilmHidden() async throws {
        let (root, store) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let rollStore = try RollStore(directory: root.appendingPathComponent("rolls", isDirectory: true))
        let filmStore = try PhotoStore(directory: root.appendingPathComponent("film-photos", isDirectory: true))
        let fix = LocationFix(latitude: 31, longitude: 121, altitude: nil, timestamp: .now)
        let normal = try store.savePhoto(data: TestImageFactory.makeHEIF(index: 1), location: fix)
        let latent = try filmStore.savePhoto(data: TestImageFactory.makeHEIF(index: 2), location: fix)
        let rollID = try rollStore.insertRoll(Roll(name: "Test", filmID: "nuanyang400", capacity: 3))
        _ = try rollStore.insertFrame(Frame(rollID: rollID, seq: 1, photoID: latent.id))
        let footprints = FootprintLibrary(photoStore: store, rollStore: rollStore,
                                          filmPhotoStore: filmStore,
                                          geocoder: FakeGeocoder(answer: "Place", counter: .init()))
        await footprints.reload()
        #expect(footprints.points.map(\.id) == [normal.id])
        var developed = try #require(try rollStore.roll(rollID))
        developed.status = "developed"
        try rollStore.updateRoll(developed)
        await footprints.reload()
        #expect(Set(footprints.points.map(\.id)) == Set([normal.id, latent.id]))
    }

    // MARK: - ⑤ LocationCenter

    @MainActor
    private final class FakeLocationProvider: LocationProviding {
        var authorized = true
        var fix: LocationFix?
        private(set) var authorizationRequests = 0
        private(set) var locationRequests = 0

        var isAuthorizationDenied: Bool { !authorized }

        func requestWhenInUseAuthorization() async -> Bool {
            authorizationRequests += 1
            return authorized
        }

        func currentLocation() async -> LocationFix? {
            locationRequests += 1
            return fix
        }
    }

    @MainActor
    @Test("LocationCenter：开关关闭不请求、授权拒绝回 nil、正常取 fix；拒绝态可观察")
    func locationCenterGating() async {
        // 开关关闭：不请求任何定位，回 nil；不视为拒绝（不出引导）
        let off = FakeLocationProvider()
        let centerOff = LocationCenter(provider: off, recordLocation: { false })
        #expect(await centerOff.fixForShot() == nil)
        #expect(off.authorizationRequests == 0)
        #expect(off.locationRequests == 0)
        #expect(centerOff.authorizationDenied == false)

        // 授权拒绝：回 nil 不阻断；发布拒绝态供中文引导（2026-10-22 接真阻塞项）
        let denied = FakeLocationProvider()
        denied.authorized = false
        let centerDenied = LocationCenter(provider: denied, recordLocation: { true })
        #expect(await centerDenied.fixForShot() == nil)
        #expect(denied.locationRequests == 0)
        #expect(centerDenied.authorizationDenied == true)

        // 授权恢复后再次 prepare：拒绝态回落、取到位置
        denied.authorized = true
        denied.fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: nil, timestamp: .now)
        await centerDenied.prepareForShooting()
        #expect(centerDenied.authorizationDenied == false)
        #expect(centerDenied.lastFix != nil)

        // 正常：取到 fix 并复用（进入拍摄读一次）
        let ok = FakeLocationProvider()
        ok.fix = LocationFix(latitude: 31.23, longitude: 121.47, altitude: nil, timestamp: .now)
        let centerOK = LocationCenter(provider: ok, recordLocation: { true })
        let fix = await centerOK.fixForShot()
        #expect(fix?.latitude == 31.23)
        #expect(centerOK.authorizationDenied == false)
        #expect(await centerOK.fixForShot() == fix)
        #expect(ok.locationRequests == 1)
    }
}
