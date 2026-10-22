//
//  SyncClient.swift
//  IFC Cam
//
//  CloudClient 的同步/配额/IAP/兑换实现（契约 /sync/*、/quota、/plans、
//  /iap/verify、/redeem 逐字对齐）。上传为 multipart/form-data（meta + bytes）。
//

import Foundation

/// 配额接口（契约 /quota、/plans）。
protocol QuotaServing: Sendable {
    func quota(accessToken: String) async throws -> QuotaInfo
    func plans() async throws -> [Plan]
}

extension CloudClient: SyncServing, QuotaServing, IAPVerifying, RedemptionServing {

    // MARK: - /sync/*

    func manifest(since: Int?, accessToken: String) async throws -> [SyncObjectMeta] {
        struct Response: Decodable {
            let objects: [SyncObjectMeta]
            let serverTime: Date
        }
        let path = since.map { "/sync/manifest?since=\($0)" } ?? "/sync/manifest"
        let response: Response = try await get(path, token: accessToken)
        return response.objects
    }

    func upload(meta: SyncObjectMeta, rollMeta: Data?, bytes: Data, accessToken: String) async throws -> Bool {
        struct Response: Decodable { let uuid: String; let version: Int; let accepted: Bool }
        // multipart/form-data：part meta（SyncObjectUploadMeta = meta + rollMeta）+ part bytes
        struct UploadMeta: Encodable {
            let uuid: String; let kind: String; let version: Int; let deviceOrigin: String
            let byteSize: Int; let contentHash: String; let rollMeta: Data?
        }
        let boundary = "ifc-\(UUID().uuidString)"
        var body = Data()
        func part(_ name: String, _ contentType: String, _ data: Data, filename: String? = nil) {
            var disposition = #"Content-Disposition: form-data; name="\#(name)""#
            if let filename { disposition += #"; filename="\#(filename)""# }
            body.append(Data("--\(boundary)\r\n\(disposition)\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        let metaData = try CloudCoders.encoder.encode(UploadMeta(
            uuid: meta.uuid, kind: meta.kind, version: meta.version, deviceOrigin: meta.deviceOrigin,
            byteSize: meta.byteSize, contentHash: meta.contentHash, rollMeta: rollMeta))
        part("meta", "application/json", metaData)
        // 字节部件必须带 filename：无文件名会被表单解析为文本字段，二进制内容遭破坏
        part("bytes", "application/octet-stream", bytes, filename: "blob")
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: makeURL("/sync/objects"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        let response: Response = try await send(request)
        return response.accepted
    }

    func download(uuid: String, accessToken: String) async throws -> (meta: SyncObjectMeta, bytes: Data) {
        var request = URLRequest(url: makeURL("/sync/objects/\(uuid)"))
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudClientError.transport("\(error)")
        }
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200...299:
            // 元数据经 X-IFC-Meta 头返回（契约）
            guard let header = http?.value(forHTTPHeaderField: "X-IFC-Meta"),
                  let metaData = header.data(using: .utf8),
                  let meta = try? CloudCoders.decoder.decode(SyncObjectMeta.self, from: metaData)
            else { throw CloudClientError.server("缺 X-IFC-Meta 头") }
            return (meta, data)
        case 401: throw CloudClientError.unauthorized
        case 404: throw CloudClientError.notFound
        case 410: throw CloudClientError.gone(CloudClient.errorMessage(data))
        default: throw CloudClientError.server("HTTP \(http?.statusCode ?? 0)")
        }
    }

    func delete(uuid: String, version: Int, accessToken: String) async throws {
        struct Body: Encodable { let uuid: String; let version: Int }
        struct Response: Decodable { let uuid: String; let version: Int; let deleted: Bool }
        let _: Response = try await post("/sync/delete", body: Body(uuid: uuid, version: version), token: accessToken)
    }

    // MARK: - /quota / /plans

    func quota(accessToken: String) async throws -> QuotaInfo {
        try await get("/quota", token: accessToken)
    }

    func plans() async throws -> [Plan] {
        struct Response: Decodable { let plans: [Plan] }
        let response: Response = try await get("/plans", token: nil)
        return response.plans
    }

    // MARK: - /iap/verify

    func verify(signedTransaction: String, accessToken: String) async throws -> Entitlement {
        struct Body: Encodable { let signedTransaction: String }
        return try await post("/iap/verify", body: Body(signedTransaction: signedTransaction), token: accessToken)
    }

    // MARK: - /redeem

    func redeem(code: String, accessToken: String) async throws -> Entitlement {
        struct Body: Encodable { let code: String }
        return try await post("/redeem", body: Body(code: code), token: accessToken)
    }
}
