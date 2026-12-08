#if os(tvOS)
import Foundation

/// An Xtream account as the user added it. The password is in the Keychain.
struct LiveTVAccount: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var server: String
    var username: String
    var createdAt: Date
}

/// The user's accounts, favourites and locked groups: small, durable user
/// choices kept in Live TV's `UserDefaults` suite. Everything downloaded from
/// providers lives in `LiveTVStore` instead, a cache tvOS may purge.
final class LiveTVAccountStore: @unchecked Sendable {
    static let shared = LiveTVAccountStore()

    private let defaults: UserDefaults
    private let keychain: LiveTVKeychain
    private let lock = NSLock()

    private enum Key {
        static let accounts = "livetv.accounts"
        static func favourites(_ id: String) -> String { "livetv.favourites.\(id)" }
        static func lockedCategories(_ id: String) -> String { "livetv.lockedCategories.\(id)" }
        static func hiddenCategories(_ id: String) -> String { "livetv.hiddenCategories.\(id)" }
    }

    init(settings: LiveTVSettings = .shared, keychain: LiveTVKeychain = .shared) {
        defaults = settings.defaults
        self.keychain = keychain
    }

    var accounts: [LiveTVAccount] {
        lock.lock(); defer { lock.unlock() }
        guard let data = defaults.data(forKey: Key.accounts),
              let accounts = try? JSONDecoder().decode([LiveTVAccount].self, from: data)
        else { return [] }
        return accounts
    }

    func credentials(for account: LiveTVAccount) -> XtreamCredentials? {
        guard let password = keychain.password(for: account.id) else { return nil }
        return XtreamCredentials(server: account.server, username: account.username, password: password)
    }

    @discardableResult
    func add(name: String, credentials: XtreamCredentials, now: Date = Date()) throws -> LiveTVAccount {
        let account = LiveTVAccount(
            id: UUID().uuidString,
            name: name.isEmpty ? (credentials.server.host ?? "Xtream") : name,
            server: credentials.server.absoluteString,
            username: credentials.username,
            createdAt: now
        )
        try keychain.setPassword(credentials.password, for: account.id)
        mutate { $0.append(account) }
        return account
    }

    func update(_ account: LiveTVAccount, password: String?) throws {
        if let password { try keychain.setPassword(password, for: account.id) }
        mutate { list in
            if let index = list.firstIndex(where: { $0.id == account.id }) { list[index] = account }
        }
    }

    func remove(_ accountID: String) {
        keychain.removePassword(for: accountID)
        mutate { $0.removeAll { $0.id == accountID } }
        defaults.removeObject(forKey: Key.favourites(accountID))
        defaults.removeObject(forKey: Key.lockedCategories(accountID))
        defaults.removeObject(forKey: Key.hiddenCategories(accountID))
    }

    // MARK: Favourites, locked and hidden groups

    func favourites(_ accountID: String) -> [Int] {
        defaults.array(forKey: Key.favourites(accountID)) as? [Int] ?? []
    }

    func setFavourite(_ streamID: Int, _ isFavourite: Bool, accountID: String) {
        var list = favourites(accountID).filter { $0 != streamID }
        if isFavourite { list.append(streamID) }
        defaults.set(list, forKey: Key.favourites(accountID))
    }

    func lockedCategories(_ accountID: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Key.lockedCategories(accountID)) ?? [])
    }

    func setLockedCategories(_ ids: Set<String>, accountID: String) {
        defaults.set(ids.sorted(), forKey: Key.lockedCategories(accountID))
    }

    func hiddenCategories(_ accountID: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Key.hiddenCategories(accountID)) ?? [])
    }

    func setHiddenCategories(_ ids: Set<String>, accountID: String) {
        defaults.set(ids.sorted(), forKey: Key.hiddenCategories(accountID))
    }

    private func mutate(_ change: (inout [LiveTVAccount]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var list = (defaults.data(forKey: Key.accounts)).flatMap {
            try? JSONDecoder().decode([LiveTVAccount].self, from: $0)
        } ?? []
        change(&list)
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Key.accounts) }
    }
}
#endif
