#if os(tvOS)
import Foundation
import Security

/// Xtream passwords and the parental PIN. A Keychain service of its own, so
/// nothing here can read or overwrite Silo's credentials.
struct LiveTVKeychain: Sendable {
    static let service = "org.silo.livetv.xtream"
    static let shared = LiveTVKeychain()
    static let parentalPINAccount = "parental-pin"

    let service: String

    init(service: String = LiveTVKeychain.service) {
        self.service = service
    }

    enum Failure: Error, Equatable {
        case status(OSStatus)
    }

    func password(for accountID: String) -> String? {
        read(accountID)
    }

    func setPassword(_ password: String, for accountID: String) throws {
        try write(password, account: accountID)
    }

    func removePassword(for accountID: String) {
        delete(accountID)
    }

    /// The viewer's API-Sports key (live match stats). Kept here rather than
    /// in Live TV's settings, so it never goes into the settings backup.
    static let apiSportsKeyAccount = "api-sports-key"

    var apiSportsKey: String? { read(Self.apiSportsKeyAccount).flatMap { $0.isEmpty ? nil : $0 } }

    func setAPISportsKey(_ key: String?) throws {
        if let key, !key.isEmpty { try write(key, account: Self.apiSportsKeyAccount) } else { delete(Self.apiSportsKeyAccount) }
    }

    var parentalPIN: String? { read(Self.parentalPINAccount) }

    func setParentalPIN(_ pin: String?) throws {
        if let pin { try write(pin, account: Self.parentalPINAccount) } else { delete(Self.parentalPINAccount) }
    }

    func removeAll() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ] as CFDictionary)
    }

    /// Every secret in this service (passwords by account ID, the PIN, the
    /// API-Sports key), for the encrypted phone backup.
    func allValues() -> [String: String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [:] }
        var values: [String: String] = [:]
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String,
                  let data = item[kSecValueData as String] as? Data,
                  let value = String(data: data, encoding: .utf8)
            else { continue }
            values[account] = value
        }
        return values
    }

    /// Replaces every secret in this service with `values` (a restore).
    func replaceAll(with values: [String: String]) throws {
        removeAll()
        for (account, value) in values {
            try write(value, account: account)
        }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func read(_ account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func write(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(baseQuery(account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(account)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    private func delete(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }
}
#endif
