import Foundation
import Security

struct KeychainCredentialStore: Sendable {
    private let serviceName = "com.leon.sonoscontroller.music-service"
    private let netEaseWebAccountKey = "netease-direct-web-account"

    func loadCredentials(forServiceID serviceID: String) -> MusicServiceCredentials? {
        loadCodable(MusicServiceCredentials.self, account: serviceID)
    }

    func saveCredentials(_ credentials: MusicServiceCredentials) throws {
        try saveCodable(credentials, account: credentials.serviceID)
    }

    func deleteCredentials(forServiceID serviceID: String) throws {
        try deleteItem(account: serviceID)
    }

    func loadNetEaseWebCredentials() -> NetEaseWebCredentials? {
        loadCodable(NetEaseWebCredentials.self, account: netEaseWebAccountKey)
    }

    func saveNetEaseWebCredentials(_ credentials: NetEaseWebCredentials) throws {
        try saveCodable(credentials, account: netEaseWebAccountKey)
    }

    func deleteNetEaseWebCredentials() throws {
        try deleteItem(account: netEaseWebAccountKey)
    }

    private func loadCodable<T: Decodable>(_ type: T.Type, account: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func saveCodable<T: Encodable>(_ value: T, account: String) throws {
        let data = try JSONEncoder().encode(value)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.operationFailed(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError.operationFailed(updateStatus)
        }
    }

    private func deleteItem(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.operationFailed(status)
        }
    }
}

enum KeychainError: LocalizedError, Sendable {
    case operationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .operationFailed(let status):
            String(localized: "系统钥匙串读写失败（状态码：\(status)）")
        }
    }
}
