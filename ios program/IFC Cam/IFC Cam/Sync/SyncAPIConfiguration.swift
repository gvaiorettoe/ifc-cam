//
//  SyncAPIConfiguration.swift
//  IFC Cam
//
//  云同步客户端配置（计划 E：客户端代码就绪，服务端部署与真实联调后置——E3）。
//  生产基址为占位 https://api.ifccam.top；本地联调经启动参数
//  -sync.baseURL http://localhost:8000 覆盖（DEBUG 仅）。
//  契约唯一真源：仓库根 server/openapi.yaml。
//

import Foundation

struct SyncAPIConfiguration: Sendable, Equatable {
    let baseURL: URL

    static let productionBaseURL = URL(string: "https://api.ifccam.top")!

    /// 解析当前基址：DEBUG 下允许 -sync.baseURL 启动参数覆盖（本地联调）；
    /// Release 恒为生产占位基址。
    static func resolve(arguments: [String] = ProcessInfo.processInfo.arguments) -> SyncAPIConfiguration {
        #if DEBUG
        if let index = arguments.firstIndex(of: "-sync.baseURL"),
           arguments.indices.contains(index + 1),
           let url = URL(string: arguments[index + 1]) {
            return SyncAPIConfiguration(baseURL: url)
        }
        #endif
        return SyncAPIConfiguration(baseURL: productionBaseURL)
    }
}
