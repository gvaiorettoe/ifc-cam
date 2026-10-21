//
//  LocationCenter.swift
//  IFC Cam
//
//  拍摄定位（决策 #22 / 2026-10-20 地点修订）：
//  - 地点记录默认开启，进入拍摄时直接触发系统「使用 App 期间」授权提示，
//    不做 App 自制二次选择框；拒绝定位不阻断拍摄（本张无位置）；
//  - 只在前台进入拍摄时读取一次位置，不申请「始终允许」后台定位；
//  - 用户可在设置关闭地点记录（AppSettings.recordLocation），关闭即不请求。
//  - 中文引导（2026-10-22 接真阻塞项）：授权被拒绝/限制时发布 authorizationDenied，
//    拍摄页据此展示「未记录拍摄地点 + 去设置」引导；开关关闭不视为拒绝。
//
//  定位经 LocationProviding 抽象，测试用假定位，不触达 Core Location。
//

import CoreLocation
import Foundation

/// 一次定位结果（Store 层只依赖此纯数据，不引入 CoreLocation）。
struct LocationFix: Sendable, Equatable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let timestamp: Date
}

@MainActor
protocol LocationProviding: AnyObject {
    /// 触发系统授权提示（仅未决定时），返回是否已可用。
    func requestWhenInUseAuthorization() async -> Bool
    /// 当前授权是否处于被拒绝/受限（引导文案展示依据；未决定不算拒绝）。
    var isAuthorizationDenied: Bool { get }
    /// 前台一次性读取当前位置；失败/超时返回 nil。
    func currentLocation() async -> LocationFix?
}

/// Core Location 生产实现：单次 requestLocation，不持续监听。
@MainActor
final class CoreLocationProvider: NSObject, LocationProviding, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var authorizationContinuation: CheckedContinuation<Bool, Never>?
    private var locationContinuation: CheckedContinuation<LocationFix?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorizationDenied: Bool {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return true
        default:
            return false
        }
    }

    func requestWhenInUseAuthorization() async -> Bool {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { cont in
                authorizationContinuation = cont
                manager.requestWhenInUseAuthorization()
            }
        @unknown default:
            return false
        }
    }

    func currentLocation() async -> LocationFix? {
        guard manager.authorizationStatus == .authorizedWhenInUse
                || manager.authorizationStatus == .authorizedAlways else { return nil }
        return await withCheckedContinuation { cont in
            locationContinuation = cont
            manager.requestLocation()
        }
    }

    // MARK: CLLocationManagerDelegate（主线程回调）

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard let cont = authorizationContinuation else { return }
            authorizationContinuation = nil
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                cont.resume(returning: true)
            default:
                cont.resume(returning: false)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard let cont = locationContinuation, let location = locations.last else { return }
            locationContinuation = nil
            cont.resume(returning: LocationFix(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
                timestamp: location.timestamp
            ))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard let cont = locationContinuation else { return }
            locationContinuation = nil
            cont.resume(returning: nil)
        }
    }
}

/// 拍摄定位中枢：进入拍摄时取一次位置，拍摄时随照片落盘。
@MainActor
@Observable
final class LocationCenter {
    /// 最近一次定位（进入拍摄时刷新；nil = 未开启/未授权/失败——本张无位置）。
    private(set) var lastFix: LocationFix?
    /// 授权被拒绝/受限（仅在地点记录开启时判定）——拍摄页据此展示中文引导。
    private(set) var authorizationDenied = false

    private let provider: any LocationProviding
    private let recordLocation: @MainActor () -> Bool

    /// recordLocation 读设置（测试注入常量，生产读 AppSettings）。
    init(provider: any LocationProviding, recordLocation: @escaping @MainActor () -> Bool) {
        self.provider = provider
        self.recordLocation = recordLocation
    }

    /// 进入拍摄界面：开关关闭或授权被拒都不阻断，只是不留位置。
    /// 授权未决定时由系统直接弹提示（2026-10-20 修订：不做 App 自制二次框）。
    /// 拒绝/受限时置 authorizationDenied，供 UI 给出去设置引导。
    func prepareForShooting() async {
        guard recordLocation() else {
            lastFix = nil
            authorizationDenied = false
            return
        }
        let granted = await provider.requestWhenInUseAuthorization()
        authorizationDenied = provider.isAuthorizationDenied
        guard granted else {
            lastFix = nil
            return
        }
        lastFix = await provider.currentLocation()
    }

    /// 拍摄时取当前可用的定位（不触发新请求；未 prepare 过时补一次）。
    func fixForShot() async -> LocationFix? {
        if lastFix == nil {
            await prepareForShooting()
        }
        return lastFix
    }
}
