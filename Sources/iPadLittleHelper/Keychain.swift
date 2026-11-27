import Foundation
import Security

/// Speicher für das Client-Secret. In Tests ersetzt durch einen Speicher im Arbeitsspeicher.
protocol SecretStore {
    func read(account: String) -> String
    /// - Returns: nil bei Erfolg, sonst eine Fehlermeldung
    func write(_ value: String, account: String) -> String?
}

/// Das Client-Secret liegt im Schlüsselbund, nicht in den Einstellungen.
struct KeychainStore: SecretStore {
    var service = "de.hochwald.iPadLittleHelper"

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read(account: String) -> String {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return data.utf8Text
    }

    func write(_ value: String, account: String) -> String? {
        let query = baseQuery(account: account)
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound ? nil : Self.describe(status)
        }
        let data = Data(value.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status == errSecSuccess ? nil : Self.describe(status)
    }

    private static func describe(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Fehler \(status)"
    }
}
