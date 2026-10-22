//
//  AuthClient.swift
//  IFC Cam
//
//  认证客户端（契约 server/openapi.yaml /auth/* 逐字对齐）：
//  邮箱验证码 / Apple 登录 / JWT 刷新 / 登出 / 互绑 / 账号档案 / 注销排期与撤销。
//  AuthServing 协议抽象——生产实现走 URLSession（本文件 CloudClient），
//  测试注入内存假服务，不走真实网络。
//

import Foundation

protocol AuthServing: Sendable {
    /// 发送邮箱验证码；开发模式（IFC_DEV_MODE=1）返回验证码本身。
    func requestEmailCode(email: String) async throws -> String?
    func verifyEmail(email: String, code: String) async throws -> TokenPair
    func signInWithApple(identityToken: String, fullName: String?) async throws -> TokenPair
    func refresh(refreshToken: String) async throws -> TokenPair
    func logout(refreshToken: String) async throws
    func bindEmail(email: String, code: String, accessToken: String) async throws -> AccountProfile
    func bindApple(identityToken: String, accessToken: String) async throws -> AccountProfile
    func account(accessToken: String) async throws -> AccountProfile
    /// 注销排期（7 天宽限）。
    func scheduleDeletion(accessToken: String) async throws -> AccountProfile
    /// 宽限期内撤销注销。
    func cancelDeletion(accessToken: String) async throws -> AccountProfile
}

/// URLSession 薄封装：JSON 请求/响应 + 契约错误映射。multipart 上传在 SyncClient。
final class CloudClient: AuthServing, @unchecked Sendable {

    let configuration: SyncAPIConfiguration
    let session: URLSession

    init(configuration: SyncAPIConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    // MARK: - AuthServing

    func requestEmailCode(email: String) async throws -> String? {
        struct Body: Encodable { let email: String }
        struct Response: Decodable { let sent: Bool; let devCode: String? }
        let response: Response = try await post("/auth/email/code", body: Body(email: email), token: nil)
        return response.devCode
    }

    func verifyEmail(email: String, code: String) async throws -> TokenPair {
        struct Body: Encodable { let email: String; let code: String }
        return try await post("/auth/email/verify", body: Body(email: email, code: code), token: nil)
    }

    func signInWithApple(identityToken: String, fullName: String?) async throws -> TokenPair {
        struct Body: Encodable { let identityToken: String; let fullName: String? }
        return try await post("/auth/apple", body: Body(identityToken: identityToken, fullName: fullName), token: nil)
    }

    func refresh(refreshToken: String) async throws -> TokenPair {
        struct Body: Encodable { let refreshToken: String }
        return try await post("/auth/refresh", body: Body(refreshToken: refreshToken), token: nil)
    }

    func logout(refreshToken: String) async throws {
        struct Body: Encodable { let refreshToken: String }
        struct Response: Decodable { let ok: Bool }
        let _: Response = try await post("/auth/logout", body: Body(refreshToken: refreshToken), token: nil)
    }

    func bindEmail(email: String, code: String, accessToken: String) async throws -> AccountProfile {
        struct Body: Encodable { let email: String; let code: String }
        return try await post("/auth/bind/email", body: Body(email: email, code: code), token: accessToken)
    }

    func bindApple(identityToken: String, accessToken: String) async throws -> AccountProfile {
        struct Body: Encodable { let identityToken: String }
        return try await post("/auth/bind/apple", body: Body(identityToken: identityToken), token: accessToken)
    }

    func account(accessToken: String) async throws -> AccountProfile {
        try await get("/account", token: accessToken)
    }

    func scheduleDeletion(accessToken: String) async throws -> AccountProfile {
        struct Empty: Encodable {}
        return try await post("/account/delete", body: Empty(), token: accessToken)
    }

    func cancelDeletion(accessToken: String) async throws -> AccountProfile {
        try await delete("/account/delete", token: accessToken)
    }

    // MARK: - HTTP 基础

    /// 契约路径 → URL。appendingPathComponent 会把 "?" 百分号编码进路径，
    /// 带查询串的路径（/sync/manifest?since=N）须拆开拼；同时规整前导斜线。
    func makeURL(_ path: String) -> URL {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let queryIndex = trimmed.firstIndex(of: "?") else {
            return configuration.baseURL.appendingPathComponent(trimmed)
        }
        let pathPart = String(trimmed[..<queryIndex])
        let queryPart = String(trimmed[trimmed.index(after: queryIndex)...])
        var components = URLComponents(
            url: configuration.baseURL.appendingPathComponent(pathPart),
            resolvingAgainstBaseURL: false)!
        components.query = queryPart
        return components.url!
    }

    func get<Response: Decodable>(_ path: String, token: String?) async throws -> Response {
        var request = URLRequest(url: makeURL(path))
        request.httpMethod = "GET"
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return try await send(request)
    }

    func post<Body: Encodable, Response: Decodable>(_ path: String, body: Body, token: String?) async throws -> Response {
        var request = URLRequest(url: makeURL(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try CloudCoders.encoder.encode(body)
        return try await send(request)
    }

    func delete<Response: Decodable>(_ path: String, token: String?) async throws -> Response {
        var request = URLRequest(url: makeURL(path))
        request.httpMethod = "DELETE"
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return try await send(request)
    }

    func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudClientError.transport("\(error)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299:
            do {
                return try CloudCoders.decoder.decode(Response.self, from: data)
            } catch {
                throw CloudClientError.server("解码失败: \(error)")
            }
        case 400: throw CloudClientError.badRequest(Self.errorMessage(data))
        case 401: throw CloudClientError.unauthorized
        case 404: throw CloudClientError.notFound
        case 409: throw CloudClientError.conflict(Self.errorMessage(data))
        case 410: throw CloudClientError.gone(Self.errorMessage(data))
        case 413: throw CloudClientError.quotaExceeded
        case 429: throw CloudClientError.rateLimited
        default: throw CloudClientError.server("HTTP \(status): \(Self.errorMessage(data))")
        }
    }

    static func errorMessage(_ data: Data) -> String {
        (try? CloudCoders.decoder.decode(CloudErrorResponse.self, from: data))?.error.message
            ?? String(data: data, encoding: .utf8) ?? ""
    }
}
