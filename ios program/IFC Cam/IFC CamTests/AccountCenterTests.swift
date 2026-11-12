//
//  AccountCenterTests.swift
//  IFC CamTests
//
//  账号会话层（AccountCenter）与订阅管理（StoreKitManager）验证：
//  假 AuthServing / 内存 TokenStoring / 假商店与 IAP 校验，不走网络、不触 Keychain：
//  ① 游客默认；邮箱验证码登录闭环；登出吊销并清令牌；
//  ② 401 自动 refresh 轮换重试一次；刷新失败回游客（本地数据不动）；
//  ③ 注销 7 天宽限状态机（排期 → gracePeriod → 撤销回 signedIn）；
//  ④ 启动恢复：已有令牌乐观 signedIn；
//  ⑤ 保存状态计数；未配置同步服务时 syncNow 安静返回空；
//  ⑥ StoreKit：购买转发 JWS → 权益缓存（离线可读）。
//

import Foundation
import Testing
@testable import IFC_Cam

// MARK: - 假件

final class MemoryTokenStore: TokenStoring, @unchecked Sendable {
    private var values: [String: String] = [:]
    func read(key: String) -> String? { values[key] }
    func write(key: String, value: String) { values[key] = value }
    func delete(key: String) { values.removeValue(forKey: key) }
}

final class FakeAuth: AuthServing, @unchecked Sendable {
    /// 当前有效 access token；account() 收到其他值即抛 401。
    var validAccess = "access-1"
    var refreshCounter = 0
    var refreshThrows = false
    var accountFailure: CloudClientError?
    var loggedOut: [String] = []
    var nextEmailCode: String? = "123456"
    /// 注销宽限终点（scheduleDeletion 后置入档案）。
    var deletionScheduledAt: Date?

    func makeProfile() -> AccountProfile {
        AccountProfile(id: "acc-1", email: "a@b.c", appleSubject: nil, plan: "free",
                       planExpiresAt: nil, bindings: ["email"],
                       devices: [], deletionScheduledAt: deletionScheduledAt)
    }

    func makePair() -> TokenPair {
        TokenPair(accessToken: validAccess, refreshToken: "refresh-\(refreshCounter)",
                  expiresIn: 900, account: makeProfile())
    }

    func requestEmailCode(email: String) async throws -> String? { nextEmailCode }

    func verifyEmail(email: String, code: String) async throws -> TokenPair {
        guard code == "123456" else { throw CloudClientError.unauthorized }
        return makePair()
    }

    func signInWithApple(identityToken: String, fullName: String?) async throws -> TokenPair {
        makePair()
    }

    func refresh(refreshToken: String) async throws -> TokenPair {
        if refreshThrows { throw CloudClientError.unauthorized }
        refreshCounter += 1
        validAccess = "access-\(refreshCounter + 1)"
        return makePair()
    }

    func logout(refreshToken: String) async throws {
        loggedOut.append(refreshToken)
    }

    func bindEmail(email: String, code: String, accessToken: String) async throws -> AccountProfile {
        makeProfile()
    }

    func bindApple(identityToken: String, accessToken: String) async throws -> AccountProfile {
        makeProfile()
    }

    func account(accessToken: String) async throws -> AccountProfile {
        if let accountFailure { throw accountFailure }
        guard accessToken == validAccess else { throw CloudClientError.unauthorized }
        return makeProfile()
    }

    func scheduleDeletion(accessToken: String) async throws -> AccountProfile {
        deletionScheduledAt = Date(timeIntervalSince1970: 1_700_800_000)
        return makeProfile()
    }

    func cancelDeletion(accessToken: String) async throws -> AccountProfile {
        deletionScheduledAt = nil
        return makeProfile()
    }
}

// MARK: - AccountCenter

@Suite("账号会话层")
@MainActor
struct AccountCenterTests {

    private func makeCenter(auth: FakeAuth = FakeAuth(),
                            tokens: MemoryTokenStore = MemoryTokenStore(),
                            syncStore: SyncStore? = nil,
                            withSyncServer: Bool = false) -> AccountCenter {
        AccountCenter(auth: auth, tokens: tokens,
                      quotaServer: nil,
                      syncServer: withSyncServer ? FakeSyncServer() : nil,
                      syncEngine: nil, syncStore: syncStore)
    }

    @Test("默认游客；不触网能力缺失时 syncNow 安静返回空")
    func guestDefault() async throws {
        let center = makeCenter()
        #expect(center.state == .guest)
        #expect(!center.isSignedIn)
        #expect(center.profile == nil)
        let results = try await center.syncNow(rollIDs: [1], normalPhotoIDs: ["x"])
        #expect(results.isEmpty)
    }

    @Test("邮箱验证码登录闭环：发码透传 devCode、验码后落令牌并转 signedIn")
    func emailSignIn() async throws {
        let auth = FakeAuth()
        let tokens = MemoryTokenStore()
        let center = makeCenter(auth: auth, tokens: tokens)
        let devCode = try await center.requestEmailCode(email: "a@b.c")
        #expect(devCode == "123456")
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        #expect(center.state == .signedIn)
        #expect(center.profile?.email == "a@b.c")
        #expect(tokens.read(key: "accessToken") == "access-1")
        #expect(tokens.read(key: "refreshToken") == "refresh-0")
    }

    @Test("登出：吊销 refresh、清本地令牌、回游客")
    func signOut() async throws {
        let auth = FakeAuth()
        let tokens = MemoryTokenStore()
        let center = makeCenter(auth: auth, tokens: tokens)
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        await center.signOut()
        #expect(center.state == .guest)
        #expect(center.profile == nil)
        #expect(tokens.read(key: "accessToken") == nil)
        #expect(auth.loggedOut == ["refresh-0"])
    }

    @Test("401 自动 refresh 轮换后重试一次，新令牌落库")
    func refreshRetry() async throws {
        let auth = FakeAuth()
        let tokens = MemoryTokenStore()
        let center = makeCenter(auth: auth, tokens: tokens)
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        // 令牌失效（服务端视角 access-1 作废）
        auth.validAccess = "stale"
        await center.reloadProfile()
        #expect(center.state == .signedIn)
        #expect(center.profile?.id == "acc-1")
        #expect(tokens.read(key: "accessToken") == "access-2")  // 轮换后新令牌
    }

    @Test("刷新失败回游客（本地数据不动）")
    func refreshFailureFallsToGuest() async throws {
        let auth = FakeAuth()
        let tokens = MemoryTokenStore()
        let center = makeCenter(auth: auth, tokens: tokens)
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        auth.validAccess = "stale"
        auth.refreshThrows = true
        await center.reloadProfile()
        #expect(center.state == .guest)
        #expect(center.profile == nil)
    }

    @Test("临时网络错误保留账号和令牌，允许稍后重试")
    func transientProfileFailureKeepsSession() async throws {
        let auth = FakeAuth()
        let tokens = MemoryTokenStore()
        let center = makeCenter(auth: auth, tokens: tokens)
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        auth.accountFailure = .transport("offline")
        await center.reloadProfile()
        #expect(center.state == .signedIn)
        #expect(center.profile?.id == "acc-1")
        #expect(tokens.read(key: "accessToken") == "access-1")
        #expect(tokens.read(key: "refreshToken") == "refresh-0")
        auth.accountFailure = nil
        await center.reloadProfile()
        #expect(center.state == .signedIn)
    }

    @Test("注销宽限：排期后进入 gracePeriod（终点可读），撤销回 signedIn")
    func deletionGracePeriod() async throws {
        let auth = FakeAuth()
        let center = makeCenter(auth: auth)
        try await center.verifyEmail(email: "a@b.c", code: "123456")
        try await center.scheduleDeletion()
        #expect(center.state == .gracePeriod(Date(timeIntervalSince1970: 1_700_800_000)))
        try await center.cancelDeletion()
        #expect(center.state == .signedIn)
    }

    @Test("启动恢复：已有令牌乐观 signedIn")
    func startupRecovery() async {
        let tokens = MemoryTokenStore()
        tokens.write(key: "accessToken", value: "access-1")
        tokens.write(key: "refreshToken", value: "refresh-0")
        let center = makeCenter(tokens: tokens)
        #expect(center.state == .signedIn)
    }

    @Test("保存状态可见：按簿记状态计数")
    func syncStatusCounts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-account-center-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let syncStore = try SyncStore(directory: root)
        for (uuid, status) in [("a", "pending"), ("b", "uploaded"), ("c", "uploaded"), ("d", "failed")] {
            try syncStore.upsert(SyncObjectRecord(
                uuid: uuid, kind: "photo", localKey: "k:\(uuid)", version: 1,
                contentHash: "h", byteSize: 1, pendingTombstone: false,
                status: status, deviceOrigin: "dev", syncedAt: nil))
        }
        let center = makeCenter(syncStore: syncStore)
        #expect(center.syncStatusCounts == (1, 2, 1))
        #expect(center.syncStatusList.count == 4)
    }
}

// MARK: - StoreKitManager

final class FakeStore: StoreKitServing, @unchecked Sendable {
    var purchasedIDs: [String] = []
    func products() async throws -> [SyncProduct] {
        [SyncProduct(id: StoreKitManager.standardProductID, displayName: "标准档", priceText: "¥6.00")]
    }
    func purchase(productID: String) async throws -> String {
        purchasedIDs.append(productID)
        return "jws-\(productID)"
    }
}

final class FakeIAPVerifier: IAPVerifying, @unchecked Sendable {
    var seenJWS: [String] = []
    func verify(signedTransaction: String, accessToken: String) async throws -> Entitlement {
        seenJWS.append(signedTransaction)
        return Entitlement(plan: "standard", source: "iap",
                           validUntil: Date(timeIntervalSince1970: 1_701_000_000),
                           originalTransactionId: "tx-1")
    }
}

@Suite("订阅与权益")
struct StoreKitManagerTests {

    @Test("购买并验证：JWS 转发 /iap/verify，权益与有效期落簿记，离线可回读")
    func purchaseAndVerify() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ifccam-storekit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let syncStore = try SyncStore(directory: root)
        let store = FakeStore()
        let verifier = FakeIAPVerifier()
        let manager = StoreKitManager(store: store, verifier: verifier, syncStore: syncStore)

        let products = try await manager.products()
        #expect(products.first?.id == StoreKitManager.standardProductID)

        let entitlement = try await manager.purchaseAndVerify(
            productID: StoreKitManager.standardProductID, accessToken: "t")
        #expect(entitlement.plan == "standard")
        #expect(store.purchasedIDs == [StoreKitManager.standardProductID])
        #expect(verifier.seenJWS == ["jws-\(StoreKitManager.standardProductID)"])
        #expect(try manager.cachedEntitlementPlan() == "standard")
        #expect(try syncStore.meta("entitlementValidUntil") != nil)
    }
}
