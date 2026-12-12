import Foundation
import Security
import LocalAuthentication

enum BalanceKeychain {
    private static func identity(_ service: String) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "api-key",
    ] }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                              userInfo: [NSLocalizedDescriptionKey:
                                "钥匙串尚未授权或已锁定，余额查询已暂停；请在设置 Key 窗口重新保存并授权"])
            }
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "钥匙串操作失败（\(status)），请检查授权或解锁登录钥匙串"])
        }
    }

    static func load(service: String = "local.menuvitals.deepseek",
                     reader: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching) throws -> String? {
        var query = identity(service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = reader(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecDecode),
                          userInfo: [NSLocalizedDescriptionKey: "钥匙串内容无法读取，请重新保存 Key"])
        }
        return key
    }

    static func save(_ key: String, service: String = "local.menuvitals.deepseek") throws {
        let data = Data(key.utf8)
        let status = SecItemUpdate(identity(service) as CFDictionary,
                                  [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = identity(service)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(SecItemAdd(item as CFDictionary, nil))
        } else { try check(status) }
    }

    static func remove(service: String = "local.menuvitals.deepseek") throws {
        let status = SecItemDelete(identity(service) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
