//
//  SyncLogicTests.swift
//  IFC CamTests
//
//  计划 E 纯函数层验证（不打网络、不开库）：
//  ① ConflictResolver：LWW（version → deviceOrigin 字典序）+ 同版本墓碑恒胜；
//  ② QuotaLedger：内容去重 / 上传增量 / 删除回收 / 计划推演（openapi.yaml /quota 算法镜像）；
//  ③ RedemptionCodeFormat：Crockford-ish base32 本地预检；
//  ④ SyncAPIConfiguration：DEBUG 启动参数覆盖与生产默认。
//

import Foundation
import Testing
@testable import IFC_Cam

@Suite("同步冲突裁决")
struct SyncConflictTests {

    private func object(version: Int, origin: String = "devA", deleted: Bool = false)
        -> (version: Int, origin: String, deleted: Bool) {
        (version, origin, deleted)
    }

    @Test("远端版本更高：更新则应用远端，墓碑则下架")
    func remoteNewer() {
        #expect(ConflictResolver.resolve(local: object(version: 1), remote: object(version: 2)) == .applyRemote)
        #expect(ConflictResolver.resolve(local: object(version: 1),
                                         remote: object(version: 2, deleted: true)) == .applyRemoteTombstone)
    }

    @Test("本地版本更高：推本地（含本地墓碑）")
    func localNewer() {
        #expect(ConflictResolver.resolve(local: object(version: 3), remote: object(version: 2)) == .pushLocal)
        #expect(ConflictResolver.resolve(local: object(version: 3, deleted: true),
                                         remote: object(version: 2)) == .pushLocal)
    }

    @Test("同版本：墓碑恒胜 update")
    func sameVersionTombstoneWins() {
        #expect(ConflictResolver.resolve(local: object(version: 2),
                                         remote: object(version: 2, deleted: true)) == .applyRemoteTombstone)
        #expect(ConflictResolver.resolve(local: object(version: 2, deleted: true),
                                         remote: object(version: 2)) == .pushLocal)
        #expect(ConflictResolver.resolve(local: object(version: 2, deleted: true),
                                         remote: object(version: 2, deleted: true)) == .noOp)
    }

    @Test("同版本同存活：deviceOrigin 字典序大者胜，相同则不动")
    func sameVersionOriginTiebreak() {
        #expect(ConflictResolver.resolve(local: object(version: 2, origin: "b-phone"),
                                         remote: object(version: 2, origin: "a-pad")) == .pushLocal)
        #expect(ConflictResolver.resolve(local: object(version: 2, origin: "a-pad"),
                                         remote: object(version: 2, origin: "b-phone")) == .applyRemote)
        #expect(ConflictResolver.resolve(local: object(version: 2, origin: "same"),
                                         remote: object(version: 2, origin: "same")) == .noOp)
    }
}

@Suite("配额记账")
struct QuotaLedgerTests {

    private func object(uuid: String, hash: String, bytes: Int, deleted: Bool = false) -> SyncObjectMeta {
        SyncObjectMeta(uuid: uuid, kind: "photo", version: 1, deviceOrigin: "dev",
                       deleted: deleted, byteSize: bytes, contentHash: hash)
    }

    @Test("占用按内容哈希去重（同内容多对象只计一次）")
    func usedBytesDedup() {
        let objects = [
            object(uuid: "a", hash: "h1", bytes: 100),
            object(uuid: "b", hash: "h1", bytes: 100),  // 同内容：不计
            object(uuid: "c", hash: "h2", bytes: 50),
            object(uuid: "d", hash: "h3", bytes: 999, deleted: true),  // 墓碑：不计
        ]
        #expect(QuotaLedger.usedBytes(objects: objects) == 150)
    }

    @Test("上传增量：内容已存活为 0，新内容全额")
    func uploadDelta() {
        let objects = [object(uuid: "a", hash: "h1", bytes: 100)]
        #expect(QuotaLedger.uploadDelta(objects: objects, newContentHash: "h1", newByteSize: 100) == 0)
        #expect(QuotaLedger.uploadDelta(objects: objects, newContentHash: "h2", newByteSize: 40) == 40)
    }

    @Test("删除回收：仍有存活引用为 0，最后引用全额回收；墓碑与未知对象不回收")
    func deleteReclaim() {
        let objects = [
            object(uuid: "a", hash: "h1", bytes: 100),
            object(uuid: "b", hash: "h1", bytes: 100),
            object(uuid: "c", hash: "h2", bytes: 50),
        ]
        #expect(QuotaLedger.deleteReclaim(objects: objects, deletingUUID: "a") == 0)
        #expect(QuotaLedger.deleteReclaim(objects: objects, deletingUUID: "c") == 50)
        #expect(QuotaLedger.deleteReclaim(objects: objects, deletingUUID: "ghost") == 0)
        let withTombstone = [object(uuid: "t", hash: "h9", bytes: 70, deleted: true)]
        #expect(QuotaLedger.deleteReclaim(objects: withTombstone, deletingUUID: "t") == 0)
    }

    @Test("计划推演：上传去重 + 删除回收按入序应用")
    func projected() {
        let objects = [object(uuid: "a", hash: "h1", bytes: 100)]
        // 传同内容(0) + 新内容(60)，再删 a（h1 仍有传入对象引用 → 回收 0）
        let result = QuotaLedger.projected(
            objects: objects,
            uploads: [(contentHash: "h1", byteSize: 100), (contentHash: "h2", byteSize: 60)],
            deletes: ["a"])
        #expect(result == 160)
    }
}

@Suite("兑换码格式")
struct RedemptionCodeFormatTests {

    @Test("归一化：去空白、转大写")
    func normalization() {
        #expect(RedemptionCodeFormat.normalized("  ifc-abcd-efgh-jkmn\n") == "IFC-ABCD-EFGH-JKMN")
    }

    @Test("合法格式：IFC-XXXX-XXXX-XXXX（小写归一化后亦通过）")
    func valid() {
        #expect(RedemptionCodeFormat.isValid("IFC-2345-6789-ABCD"))
        #expect(RedemptionCodeFormat.isValid("ifc-wxyz-hjkm-npqr"))
    }

    @Test("非法：易混字符 0/O/1/I/L/U、段数不足、前缀错误、长度不符")
    func invalid() {
        #expect(!RedemptionCodeFormat.isValid("IFC-0234-6789-ABCD"))   // 含 0
        #expect(!RedemptionCodeFormat.isValid("IFC-O234-6789-ABCD"))   // 含 O
        #expect(!RedemptionCodeFormat.isValid("IFC-1234-6789-ABCD"))   // 含 1
        #expect(!RedemptionCodeFormat.isValid("IFC-I234-6789-ABCD"))   // 含 I
        #expect(!RedemptionCodeFormat.isValid("IFC-L234-6789-ABCD"))   // 含 L
        #expect(!RedemptionCodeFormat.isValid("IFC-U234-6789-ABCD"))   // 含 U
        #expect(!RedemptionCodeFormat.isValid("IFC-2345-6789"))        // 段数不足
        #expect(!RedemptionCodeFormat.isValid("ABC-2345-6789-WXYZ"))   // 前缀错
        #expect(!RedemptionCodeFormat.isValid("IFC-23456-6789-WXYZ"))  // 段长错
        #expect(!RedemptionCodeFormat.isValid(""))
    }
}

@Suite("同步客户端配置")
struct SyncAPIConfigurationTests {

    @Test("默认生产占位基址")
    func productionDefault() {
        let config = SyncAPIConfiguration.resolve(arguments: ["ifccam"])
        #expect(config.baseURL == SyncAPIConfiguration.productionBaseURL)
    }

    @Test("DEBUG 启动参数覆盖基址（本地联调）")
    func debugOverride() {
        let config = SyncAPIConfiguration.resolve(
            arguments: ["ifccam", "-sync.baseURL", "http://localhost:8765"])
        #expect(config.baseURL == URL(string: "http://localhost:8765"))
    }
}
