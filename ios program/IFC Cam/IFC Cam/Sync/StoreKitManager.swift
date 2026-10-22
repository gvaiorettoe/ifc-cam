//
//  StoreKitManager.swift
//  IFC Cam
//
//  订阅（计划 E；产品 id 契约见 server/README.md）：
//  - top.ifccam.app.plan.standard.monthly（标准档 ¥6/月 20GB）
//  - top.ifccam.app.plan.pro.monthly（Pro 档无损原底）
//  StoreKit 2 购买 → 签名交易 JWS 转交 /iap/verify → 权益缓存。
//  StoreKitServing 协议抽象：真实购买面板待真机（付费账号 E5）；
//  测试注入假实现，覆盖转发与权益缓存。
//

import Foundation
import StoreKit

/// 商店抽象（真实 = StoreKit 2；测试 = 假实现）。
protocol StoreKitServing: Sendable {
    /// 商品清单（上架顺序按数组）。
    func products() async throws -> [SyncProduct]
    /// 购买并返回签名交易 JWS。
    func purchase(productID: String) async throws -> String
}

struct SyncProduct: Equatable, Sendable {
    let id: String
    let displayName: String
    let priceText: String
}

/// IAP 验证接口（契约 /iap/verify）。
protocol IAPVerifying: Sendable {
    func verify(signedTransaction: String, accessToken: String) async throws -> Entitlement
}

nonisolated final class StoreKitManager: @unchecked Sendable {

    static let standardProductID = "top.ifccam.app.plan.standard.monthly"
    static let proProductID = "top.ifccam.app.plan.pro.monthly"

    private let store: StoreKitServing
    private let verifier: IAPVerifying
    private let syncStore: SyncStore

    init(store: StoreKitServing, verifier: IAPVerifying, syncStore: SyncStore) {
        self.store = store
        self.verifier = verifier
        self.syncStore = syncStore
    }

    func products() async throws -> [SyncProduct] {
        try await store.products()
    }

    /// 购买并验证：JWS → /iap/verify → 权益缓存（SyncStore meta）。
    @discardableResult
    func purchaseAndVerify(productID: String, accessToken: String) async throws -> Entitlement {
        let jws = try await store.purchase(productID: productID)
        let entitlement = try await verifier.verify(signedTransaction: jws, accessToken: accessToken)
        try syncStore.setMeta("entitlementPlan", value: entitlement.plan)
        if let validUntil = entitlement.validUntil {
            try syncStore.setMeta("entitlementValidUntil", value: ISO8601DateFormatter().string(from: validUntil))
        }
        return entitlement
    }

    /// 缓存权益（离线可读）。
    func cachedEntitlementPlan() throws -> String? {
        try syncStore.meta("entitlementPlan")
    }
}

// MARK: - StoreKit 2 真实实现（真机；测试不触达）

final class SystemStoreKit: StoreKitServing {
    func products() async throws -> [SyncProduct] {
        let products = try await Product.products(for: [
            StoreKitManager.standardProductID, StoreKitManager.proProductID,
        ])
        return products.map { SyncProduct(id: $0.id, displayName: $0.displayName, priceText: $0.displayPrice) }
    }

    func purchase(productID: String) async throws -> String {
        guard let product = try await Product.products(for: [productID]).first else {
            throw StoreKitPurchaseError.productMissing
        }
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            switch verification {
            case .verified:
                // JWS 挂在 VerificationResult 上（未解包前取，已验证即可信）
                return verification.jwsRepresentation
            case .unverified(_, let error):
                throw error
            }
        case .userCancelled:
            throw StoreKitPurchaseError.cancelled
        case .pending:
            throw StoreKitPurchaseError.pending
        @unknown default:
            throw StoreKitPurchaseError.pending
        }
    }
}

enum StoreKitPurchaseError: Error, Equatable {
    case productMissing
    case cancelled
    case pending
}
