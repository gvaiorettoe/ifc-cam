//
//  RedemptionClient.swift
//  IFC Cam
//
//  兑换码（计划 E4）：本地格式校验先于网络（Crockford-ish base32：
//  字母表 23456789ABCDEFGHJKMNPQRSTVWXYZ——不含 0/O/1/I/L/U 防误读），
//  格式 IFC-XXXX-XXXX-XXXX；/redeem 兑换 → 权益。
//

import Foundation

/// 兑换码格式（本地预检，避免无效请求打服务器）。
enum RedemptionCodeFormat {
    /// 归一化：去空白、转大写。
    static func normalized(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// 合法性格式：IFC-XXXX-XXXX-XXXX，字母表不含 0/O/1/I/L/U。
    static func isValid(_ code: String) -> Bool {
        let pattern = #"^IFC-[23456789ABCDEFGHJKMNPQRSTVWXYZ]{4}-[23456789ABCDEFGHJKMNPQRSTVWXYZ]{4}-[23456789ABCDEFGHJKMNPQRSTVWXYZ]{4}$"#
        return normalized(code).range(of: pattern, options: .regularExpression) != nil
    }
}

/// 兑换接口（契约 /redeem）。
protocol RedemptionServing: Sendable {
    func redeem(code: String, accessToken: String) async throws -> Entitlement
}

struct RedemptionClient: Sendable {
    let server: RedemptionServing

    /// 先本地格式校验（无效抛 invalidFormat，不打网络）。
    func redeem(code: String, accessToken: String) async throws -> Entitlement {
        let normalized = RedemptionCodeFormat.normalized(code)
        guard RedemptionCodeFormat.isValid(normalized) else {
            throw RedemptionError.invalidFormat
        }
        return try await server.redeem(code: normalized, accessToken: accessToken)
    }
}

enum RedemptionError: Error, Equatable {
    case invalidFormat
}
