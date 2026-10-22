//
//  KeychainStore.swift
//  IFC Cam
//
//  令牌存储：协议抽象 + Keychain 实现（SecItem，kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
//  ——换机不随备份走，令牌按设备重新登录）。测试注入内存实现，不触达系统 Keychain。
//

import Foundation
import Security

protocol TokenStoring: Sendable {
    func read(key: String) -> String?
    func write(key: String, value: String)
    func delete(key: String)
}

/// Keychain 令牌存储（仅存 access/refresh 两个键）。
struct KeychainTokenStore: TokenStoring {
    private let service = "top.ifccam.app.auth"

    func read(key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(key: String, value: String) {
        let data = Data(value.utf8)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        // 先删后写（upsert；SecItemUpdate 仅限已有项）
        SecItemDelete(query as CFDictionary)
        var insert = query
        insert[kSecValueData] = data
        insert[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(insert as CFDictionary, nil)
    }

    func delete(key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
