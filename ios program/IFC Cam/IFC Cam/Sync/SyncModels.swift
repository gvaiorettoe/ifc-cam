//
//  SyncModels.swift
//  IFC Cam
//
//  契约模型（server/openapi.yaml 的 Swift 对应；字段名/枚举值逐字对齐）。
//

import Foundation

/// 令牌对（/auth/* 响应）。
struct TokenPair: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let account: AccountProfile?
}

/// 账号档案（/account、/auth/* 200 响应内嵌）。
struct AccountProfile: Codable, Equatable, Sendable {
    let id: String
    let email: String?
    let appleSubject: String?
    let plan: String                // free | standard | pro
    let planExpiresAt: Date?
    let bindings: [String]          // email | apple
    let devices: [DeviceInfo]
    /// 非 nil = 注销排期中（7 天宽限；该时刻即宽限终点）。
    let deletionScheduledAt: Date?

    struct DeviceInfo: Codable, Equatable, Sendable {
        let deviceOrigin: String
        let lastSeenAt: Date?
    }
}

/// 同步对象元数据（manifest / 上传 meta）。
struct SyncObjectMeta: Codable, Equatable, Sendable {
    let uuid: String
    let kind: String                // roll | photo | rendered
    let version: Int
    let deviceOrigin: String
    let deleted: Bool
    let byteSize: Int
    /// 配额去重的 path-key（字节对象 = 内容 sha256）。
    let contentHash: String
}

/// 套餐。
struct Plan: Codable, Equatable, Sendable {
    let id: String
    let capBytes: Int
    let losslessOriginals: Bool
    let priceCNYMonthly: Double
    let productID: String?
}

/// 权益（IAP 验证 / 兑换码 200 响应）。
struct Entitlement: Codable, Equatable, Sendable {
    let plan: String
    let source: String              // iap | redeem | admin
    let validUntil: Date?
    let originalTransactionId: String?
}

/// 配额（/quota 响应）。
struct QuotaInfo: Codable, Equatable, Sendable {
    let plan: String
    let usedBytes: Int
    let capBytes: Int
}

/// 统一错误响应。
struct CloudErrorResponse: Codable, Equatable, Sendable {
    struct Detail: Codable, Equatable, Sendable {
        let code: String
        let message: String
    }
    let error: Detail
}

/// 客户端错误。
enum CloudClientError: Error, Equatable {
    case unauthorized
    case notFound
    case conflict(String)
    case quotaExceeded
    case rateLimited
    case badRequest(String)
    case gone(String)
    case server(String)
    case transport(String)
}

/// 契约一致的 JSON 编解码（ISO8601 日期）。
enum CloudCoders {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // 确定性编码：键序固定——快照 contentHash 才稳定，幂等跳过才成立
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}
