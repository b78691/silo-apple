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
