//
//  AccountCenter.swift
//  IFC Cam
//
//  账号与同步会话层（计划 E 客户端门面）：
//  - 状态机：guest（游客，默认）→ signedIn → gracePeriod（注销排期 7 天宽限）；
//  - 令牌存 Keychain（TokenStoring 抽象）；401 自动 refresh 重试一次；
//  - 同步手动单选：SyncEngine 推送选中卷/照片；保存状态可见（pending/uploaded/failed 计数与清单）；
//  - 套餐/配额/兑换/注销排期。
//  游客模式纯客户端：无账号时本中心不触网（决策 D11）。
//

import Foundation

@MainActor
@Observable
final class AccountCenter {

    enum State: Equatable {
        case guest
        case signedIn
        /// 注销排期中（值为宽限终点）。
        case gracePeriod(Date)
    }

    private(set) var state: State = .guest
    private(set) var profile: AccountProfile?
    private(set) var quota: QuotaInfo?
    private(set) var lastError: String?

    private let auth: AuthServing
    private let tokens: TokenStoring
    private let quotaServer: QuotaServing?
    private let syncServer: SyncServing?
    private let syncEngine: SyncEngine?
    private let syncStore: SyncStore?

    private static let accessKey = "accessToken"
    private static let refreshKey = "refreshToken"

    init(auth: AuthServing, tokens: TokenStoring,
         quotaServer: QuotaServing? = nil, syncServer: SyncServing? = nil,
         syncEngine: SyncEngine? = nil, syncStore: SyncStore? = nil) {
        self.auth = auth
        self.tokens = tokens
        self.quotaServer = quotaServer
        self.syncServer = syncServer
        self.syncEngine = syncEngine
        self.syncStore = syncStore
        // 启动恢复：有令牌即乐观置 signedIn，档案拉取校正（含宽限期与失效回游客）
        if tokens.read(key: Self.accessKey) != nil {
            state = .signedIn
            Task { await reloadProfile() }
        }
    }

    var isSignedIn: Bool { state != .guest }

    // MARK: - 登录

    /// 邮箱验证码：发送（开发模式返回验证码供联调）。
    @discardableResult
    func requestEmailCode(email: String) async throws -> String? {
        try await auth.requestEmailCode(email: email)
    }

    func verifyEmail(email: String, code: String) async throws {
        let pair = try await auth.verifyEmail(email: email, code: code)
        adopt(pair)
    }

    func signInWithApple(identityToken: String, fullName: String?) async throws {
        let pair = try await auth.signInWithApple(identityToken: identityToken, fullName: fullName)
        adopt(pair)
    }

    /// 登出：吊销 refresh + 清本地令牌 → 游客。
    func signOut() async {
        if let refresh = tokens.read(key: Self.refreshKey) {
            try? await auth.logout(refreshToken: refresh)
        }
        tokens.delete(key: Self.accessKey)
        tokens.delete(key: Self.refreshKey)
        profile = nil
        quota = nil
        state = .guest
    }

    private func adopt(_ pair: TokenPair) {
        tokens.write(key: Self.accessKey, value: pair.accessToken)
        tokens.write(key: Self.refreshKey, value: pair.refreshToken)
        profile = pair.account
        state = Self.state(for: pair.account)
    }

    // MARK: - 档案 / 配额

    /// 拉取档案与配额（401 自动刷新重试一次；刷新失败回游客）。
    func reloadProfile() async {
        do {
            let account: AccountProfile = try await withValidToken { try await auth.account(accessToken: $0) }
            profile = account
            state = Self.state(for: account)
            if let quotaServer {
                quota = try? await withValidToken { try await quotaServer.quota(accessToken: $0) }
            }
        } catch {
            // Network/server errors do not revoke local sign-in state.
            lastError = error.localizedDescription
            if (error as? CloudClientError) == .unauthorized {
                tokens.delete(key: Self.accessKey)
                tokens.delete(key: Self.refreshKey)
                state = .guest
                profile = nil
            }
        }
    }

    private static func state(for profile: AccountProfile?) -> State {
        if let until = profile?.deletionScheduledAt { return .gracePeriod(until) }
        return profile == nil ? .guest : .signedIn
    }

    // MARK: - 注销排期（7 天宽限）

    func scheduleDeletion() async throws {
        let account: AccountProfile = try await withValidToken { try await auth.scheduleDeletion(accessToken: $0) }
        profile = account
        state = Self.state(for: account)
    }

    func cancelDeletion() async throws {
        let account: AccountProfile = try await withValidToken { try await auth.cancelDeletion(accessToken: $0) }
        profile = account
        state = Self.state(for: account)
    }

    // MARK: - 同步（手动单选）

    /// 保存状态可见：逐对象状态计数。
    var syncStatusCounts: (pending: Int, uploaded: Int, failed: Int) {
        guard let syncStore else { return (0, 0, 0) }
        let all = (try? syncStore.allObjects()) ?? []
        return (
            all.filter { $0.status == "pending" }.count,
            all.filter { $0.status == "uploaded" }.count,
            all.filter { $0.status == "failed" }.count
        )
    }

    var syncStatusList: [SyncObjectRecord] {
        (try? syncStore?.allObjects()) ?? []
    }

    /// 手动单选同步：推送选中卷与普通照片。
    @discardableResult
    func syncNow(rollIDs: [Int64], normalPhotoIDs: [String]) async throws -> [String: Bool] {
        guard let syncServer, let syncEngine else { return [:] }
        return try await withValidToken { token in
            try await syncEngine.push(rollIDs: rollIDs, normalPhotoIDs: normalPhotoIDs,
                                      server: syncServer, accessToken: token)
        }
    }

    // MARK: - 令牌

    /// 带有效令牌执行：401 → refresh 轮换后重试一次。
    private func withValidToken<T>(_ call: (String) async throws -> T) async throws -> T {
        guard let access = tokens.read(key: Self.accessKey) else {
            throw CloudClientError.unauthorized
        }
        do {
            return try await call(access)
        } catch CloudClientError.unauthorized {
            guard let refresh = tokens.read(key: Self.refreshKey) else {
                throw CloudClientError.unauthorized
            }
            let pair = try await auth.refresh(refreshToken: refresh)
            adopt(pair)
            return try await call(pair.accessToken)
        }
    }
}

// MARK: - 生产装配

extension AccountCenter {
    /// 生产装配：URLSession 客户端（契约 server/openapi.yaml）+ Keychain 令牌 +
    /// Documents/sync 簿记 + 手动单选同步引擎。
    /// 基址经 SyncAPIConfiguration.resolve()（DEBUG 可用 -sync.baseURL 指向本地服务端，E3）。
    /// 普通照片库启动失败（store=nil）时引擎照常装配：此时选择器里普通照片列表为空，
    /// 引擎的普通照片源永不会被取数，回退占位不影响卷同步。
    static func production(library: RollLibrary, normalPhotos: NormalPhotoLibrary) -> AccountCenter {
        let configuration = SyncAPIConfiguration.resolve()
        let client = CloudClient(configuration: configuration)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let syncStore = try? SyncStore(directory: docs.appendingPathComponent("sync", isDirectory: true))
        let engine = syncStore.map {
            SyncEngine(rollStore: library.rollStore, photoStore: library.photoStore,
                       normalPhotoStore: normalPhotos.store ?? library.photoStore, syncStore: $0)
        }
        return AccountCenter(auth: client, tokens: KeychainTokenStore(),
                             quotaServer: client, syncServer: client,
                             syncEngine: engine, syncStore: syncStore)
    }
}
