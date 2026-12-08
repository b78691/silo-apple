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
        static func categoryOrder(_ id: String) -> String { "livetv.categoryOrder.\(id)" }
        static func recentChannels(_ id: String) -> String { "livetv.recentChannels.\(id)" }
        static func lastCategory(_ id: String) -> String { "livetv.lastCategory.\(id)" }
        static let activeAccount = "livetv.activeAccount"
    }

    /// Channels kept in Recent, newest first.
    static let recentCapacity = 20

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

    /// The account the guide shows: the one picked last, else the first.
    var activeAccount: LiveTVAccount? {
        let list = accounts
        let id = defaults.string(forKey: Key.activeAccount)
        return list.first { $0.id == id } ?? list.first
    }

    func setActiveAccount(_ accountID: String) {
        defaults.set(accountID, forKey: Key.activeAccount)
    }

    /// An account already added for this server and username, if any (the
    /// same login twice would share one provider connection limit and sync
    /// everything twice).
    func existingAccount(for credentials: XtreamCredentials, excluding id: String? = nil) -> LiveTVAccount? {
        // Both sides are normalised: `server` is stored as the credentials' URL.
        accounts.first { account in
            account.id != id
                && account.server.lowercased() == credentials.server.absoluteString.lowercased()
                && account.username == credentials.username
        }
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
        defaults.removeObject(forKey: Key.categoryOrder(accountID))
        defaults.removeObject(forKey: Key.recentChannels(accountID))
        defaults.removeObject(forKey: Key.lastCategory(accountID))
        defaults.removeObject(forKey: LiveTVSettings.lastChannelKey(accountID))
        if defaults.string(forKey: Key.activeAccount) == accountID {
            defaults.removeObject(forKey: Key.activeAccount)
        }
    }

    // MARK: Recent channels and the last group

    /// Channels watched on the account, newest first.
    func recentChannels(_ accountID: String) -> [Int] {
        defaults.array(forKey: Key.recentChannels(accountID)) as? [Int] ?? []
    }

    /// Puts a channel at the front of Recent (once, capped).
    func noteWatched(_ streamID: Int, accountID: String) {
        var list = recentChannels(accountID).filter { $0 != streamID }
        list.insert(streamID, at: 0)
        defaults.set(Array(list.prefix(Self.recentCapacity)), forKey: Key.recentChannels(accountID))
    }

    /// The group the guide showed last on the account.
    func lastCategory(_ accountID: String) -> String? {
        defaults.string(forKey: Key.lastCategory(accountID))
    }

    func setLastCategory(_ categoryID: String, accountID: String) {
        defaults.set(categoryID, forKey: Key.lastCategory(accountID))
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

    /// The user's category order (category ids), empty for the provider's.
    func categoryOrder(_ accountID: String) -> [String] {
        defaults.stringArray(forKey: Key.categoryOrder(accountID)) ?? []
    }

    func setCategoryOrder(_ ids: [String], accountID: String) {
        if ids.isEmpty { defaults.removeObject(forKey: Key.categoryOrder(accountID)) }
        else { defaults.set(ids, forKey: Key.categoryOrder(accountID)) }
    }

    /// `categories` in the user's order; groups the order doesn't mention
    /// (new ones from the provider) keep their provider position after them.
    static func applyOrder<T>(_ order: [String], to categories: [T], id: (T) -> String) -> [T] {
        guard !order.isEmpty else { return categories }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return categories.enumerated().sorted { a, b in
            switch (rank[id(a.element)], rank[id(b.element)]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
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
