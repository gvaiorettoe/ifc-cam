//
//  CloudClientTests.swift
//  IFC CamTests
//
//  HTTP 层（CloudClient）契约验证：MockURLProtocol 拦截，不走真实网络——
//  ① GET /plans 解码与请求路径（无双重斜线、无多余编码）；
//  ② /sync/manifest 查询串原样到达（修 appendingPathComponent 编码 "?" 的缺陷）；
//  ③ 统一错误映射：400/401/404/409/410/413/429/500 → CloudClientError；
//  ④ multipart 上传：meta/bytes 两部件、边界与授权头；
//  ⑤ 下载：X-IFC-Meta 头解码；410 → gone。
//

import Foundation
import Testing
@testable import IFC_Cam

/// 拦截式 URLProtocol：handler 全权决定响应，并记录请求供断言。
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    struct Recorded {
        let method: String
        let path: String
        let query: String?
        let authorization: String?
        let contentType: String?
        let body: Data?
    }

    nonisolated(unsafe) static var handler: ((URLRequest) -> (status: Int, body: Data, headers: [String: String]))?
    nonisolated(unsafe) static var lastRequest: Recorded?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        // URLSession 可能把 httpBody 挪进 httpBodyStream，两处都要读
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            var data = Data()
            stream.open()
            defer { stream.close() }
            while stream.hasBytesAvailable {
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer[..<count])
            }
            body = data
        }
        Self.lastRequest = Recorded(
            method: request.httpMethod ?? "",
            path: url.path,
            query: url.query,
            authorization: request.value(forHTTPHeaderField: "Authorization"),
            contentType: request.value(forHTTPHeaderField: "Content-Type"),
            body: body)
        let (status, responseBody, headers) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("云客户端 HTTP 层", .serialized)
struct CloudClientTests {

    private func makeClient() -> CloudClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return CloudClient(
            configuration: SyncAPIConfiguration(baseURL: URL(string: "https://ifc.test")!),
            session: URLSession(configuration: configuration))
    }

    private func jsonResponse(_ json: String, status: Int = 200,
                              headers: [String: String] = [:]) -> (Int, Data, [String: String]) {
        (status, Data(json.utf8), headers)
    }

    // MARK: - 请求形状

    @Test("GET /plans：路径无双重斜线、不带授权头，清单解码")
    func plans() async throws {
        MockURLProtocol.handler = { _ in
            self.jsonResponse("""
            {"plans":[{"id":"standard","capBytes":21474836480,"losslessOriginals":false,\
            "priceCNYMonthly":6.0,"productID":"top.ifccam.app.plan.standard.monthly"}]}
            """)
        }
        let plans = try await makeClient().plans()
        #expect(plans.count == 1)
        #expect(plans[0].id == "standard")
        #expect(plans[0].capBytes == 21_474_836_480)
        #expect(MockURLProtocol.lastRequest?.path == "/plans")
        #expect(MockURLProtocol.lastRequest?.authorization == nil)
    }

    @Test("manifest?since=N：查询串原样到达（不经路径编码）")
    func manifestQuery() async throws {
        MockURLProtocol.handler = { _ in
            self.jsonResponse(#"{"objects":[],"serverTime":"2026-10-22T12:00:00Z"}"#)
        }
        let objects = try await makeClient().manifest(since: 41, accessToken: "tk")
        #expect(objects.isEmpty)
        #expect(MockURLProtocol.lastRequest?.path == "/sync/manifest")
        #expect(MockURLProtocol.lastRequest?.query == "since=41")
        #expect(MockURLProtocol.lastRequest?.authorization == "Bearer tk")
    }

    // MARK: - 错误映射

    @Test("状态码 → CloudClientError 逐档映射；契约错误体取 message")
    func errorMapping() async {
        let cases: [(Int, CloudClientError)] = [
            (400, .badRequest("参数错")), (401, .unauthorized), (404, .notFound),
            (409, .conflict("版本冲突")), (410, .gone("已删除")),
            (413, .quotaExceeded), (429, .rateLimited),
            (500, .server("HTTP 500: 服务异常")),
        ]
        for (status, expected) in cases {
            MockURLProtocol.handler = { _ in
                self.jsonResponse(#"{"error":{"code":"x","message":"\#(message(for: status))"}}"#,
                                  status: status)
            }
            do {
                let _: QuotaInfo = try await makeClient().quota(accessToken: "tk")
                Issue.record("HTTP \(status) 未抛错")
            } catch let error as CloudClientError {
                #expect(error == expected, "HTTP \(status) 映射不符：\(error)")
            } catch {
                Issue.record("HTTP \(status) 抛出非契约错误：\(error)")
            }
        }
    }

    private func message(for status: Int) -> String {
        switch status {
        case 400: return "参数错"
        case 409: return "版本冲突"
        case 410: return "已删除"
        default: return "服务异常"
        }
    }

    // MARK: - 上传 / 下载

    @Test("上传：multipart 两部件（meta JSON + bytes），边界与授权头正确")
    func uploadMultipart() async throws {
        MockURLProtocol.handler = { _ in
            self.jsonResponse(#"{"uuid":"u-1","version":1,"accepted":true}"#)
        }
        let meta = SyncObjectMeta(uuid: "u-1", kind: "photo", version: 1, deviceOrigin: "devA",
                                  deleted: false, byteSize: 5, contentHash: "abc123")
        let accepted = try await makeClient().upload(meta: meta, rollMeta: nil,
                                                     bytes: Data("hello".utf8), accessToken: "tk")
        #expect(accepted)
        let request = try #require(MockURLProtocol.lastRequest)
        #expect(request.method == "POST")
        #expect(request.path == "/sync/objects")
        #expect(request.authorization == "Bearer tk")
        let contentType = try #require(request.contentType)
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        let body = String(decoding: request.body ?? Data(), as: UTF8.self)
        #expect(body.contains(#"name="meta""#))
        #expect(body.contains(#"name="bytes""#))
        #expect(body.contains("hello"))
        #expect(body.contains("\"uuid\":\"u-1\""))
        #expect(body.contains("\"contentHash\":\"abc123\""))
    }

    @Test("下载：X-IFC-Meta 头解码元数据，字节原样返回")
    func download() async throws {
        let metaJSON = #"{"uuid":"u-2","kind":"photo","version":3,"deviceOrigin":"devB","deleted":false,"byteSize":4,"contentHash":"deadbeef"}"#
        MockURLProtocol.handler = { _ in
            (200, Data("data".utf8), ["X-IFC-Meta": metaJSON])
        }
        let (meta, bytes) = try await makeClient().download(uuid: "u-2", accessToken: "tk")
        #expect(meta.uuid == "u-2" && meta.version == 3 && meta.deviceOrigin == "devB")
        #expect(bytes == Data("data".utf8))
        #expect(MockURLProtocol.lastRequest?.path == "/sync/objects/u-2")
    }

    @Test("下载 410 → gone；缺 X-IFC-Meta 头 → server 错误")
    func downloadEdge() async throws {
        MockURLProtocol.handler = { _ in
            self.jsonResponse(#"{"error":{"code":"deleted","message":"已删除"}}"#, status: 410)
        }
        await #expect(throws: CloudClientError.gone("已删除")) {
            _ = try await makeClient().download(uuid: "u-3", accessToken: "tk")
        }
        MockURLProtocol.handler = { _ in (200, Data("x".utf8), [:]) }
        await #expect(throws: CloudClientError.self) {
            _ = try await makeClient().download(uuid: "u-4", accessToken: "tk")
        }
    }
}
