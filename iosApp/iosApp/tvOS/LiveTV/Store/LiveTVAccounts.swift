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
        static func hiddenChannels(_ id: String) -> String { "livetv.hiddenChannels.\(id)" }
        static func channelNames(_ id: String) -> String { "livetv.channelNames.\(id)" }
        static func customGroups(_ id: String) -> String { "livetv.customGroups.\(id)" }
        static func customGuideURL(_ id: String) -> String { "livetv.customGuideURL.\(id)" }
        static func categoryNames(_ id: String) -> String { "livetv.categoryNames.\(id)" }
    }

    /// Channels kept in Recent, newest first.
    static let recentCapacity = 20

    init(settings: LiveTVSettings = .shared, keychain: LiveTVKeychain = .shared) {
        defaults = settings.defaults
        self.keychain = keychain
    }

    /// Read on every redraw of some views, so decoded once and kept until
    /// the list changes (`mutate`).
    var accounts: [LiveTVAccount] {
        lock.lock(); defer { lock.unlock() }
        if let cachedAccounts { return cachedAccounts }
        let decoded = decodeAccounts()
        cachedAccounts = decoded
        return decoded
    }

    private var cachedAccounts: [LiveTVAccount]?

    /// Under `lock`.
    private func decodeAccounts() -> [LiveTVAccount] {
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
        favouritesChanged()
        defaults.removeObject(forKey: Key.lockedCategories(accountID))
        defaults.removeObject(forKey: Key.hiddenCategories(accountID))
        defaults.removeObject(forKey: Key.categoryOrder(accountID))
        defaults.removeObject(forKey: Key.recentChannels(accountID))
        defaults.removeObject(forKey: Key.lastCategory(accountID))
        defaults.removeObject(forKey: Key.hiddenChannels(accountID))
        defaults.removeObject(forKey: Key.channelNames(accountID))
        defaults.removeObject(forKey: Key.customGroups(accountID))
        defaults.removeObject(forKey: Key.customGuideURL(accountID))
        defaults.removeObject(forKey: Key.categoryNames(accountID))
        LiveTVChannelPrefs.shared.removeAccount(accountID)
        defaults.removeObject(forKey: LiveTVSettings.lastChannelKey(accountID))
        if defaults.string(forKey: Key.activeAccount) == accountID {
            defaults.removeObject(forKey: Key.activeAccount)
        }
    }

    // MARK: Channel edits

    /// Channels the user hid one by one (left out of every group).
    func hiddenChannels(_ accountID: String) -> Set<Int> {
        Set(defaults.array(forKey: Key.hiddenChannels(accountID)) as? [Int] ?? [])
    }

    func setChannelHidden(_ streamID: Int, _ hidden: Bool, accountID: String) {
        var set = hiddenChannels(accountID)
        if hidden { set.insert(streamID) } else { set.remove(streamID) }
        defaults.set(set.sorted(), forKey: Key.hiddenChannels(accountID))
    }

    /// The user's names for channels, by stream id.
    func channelNames(_ accountID: String) -> [Int: String] {
        let stored = defaults.dictionary(forKey: Key.channelNames(accountID)) as? [String: String] ?? [:]
        return Dictionary(stored.compactMap { key, value in Int(key).map { ($0, value) } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Renames a channel; an empty name restores the provider's.
    func setChannelName(_ name: String?, streamID: Int, accountID: String) {
        var stored = defaults.dictionary(forKey: Key.channelNames(accountID)) as? [String: String] ?? [:]
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        stored[String(streamID)] = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        defaults.set(stored, forKey: Key.channelNames(accountID))
    }

    func customGroups(_ accountID: String) -> [LiveTVCustomGroup] {
        guard let data = defaults.data(forKey: Key.customGroups(accountID)) else { return [] }
        return (try? JSONDecoder().decode([LiveTVCustomGroup].self, from: data)) ?? []
    }

    func setCustomGroups(_ groups: [LiveTVCustomGroup], accountID: String) {
        if let data = try? JSONEncoder().encode(groups) { defaults.set(data, forKey: Key.customGroups(accountID)) }
    }

    /// Adds a group and returns it.
    @discardableResult
    func addCustomGroup(named name: String, accountID: String) -> LiveTVCustomGroup {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let group = LiveTVCustomGroup(id: UUID().uuidString, name: trimmed.isEmpty ? "My Group" : trimmed, streamIDs: [])
        setCustomGroups(customGroups(accountID) + [group], accountID: accountID)
        return group
    }

    /// Adds a channel to a group (at the end) or takes it out.
    func setChannel(_ streamID: Int, inGroup groupID: String, _ member: Bool, accountID: String) {
        var groups = customGroups(accountID)
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].streamIDs.removeAll { $0 == streamID }
        if member { groups[index].streamIDs.append(streamID) }
        setCustomGroups(groups, accountID: accountID)
    }

    /// Favourites in a new order (Settings › Favourites order).
    func setFavouritesOrder(_ streamIDs: [Int], accountID: String) {
        defaults.set(streamIDs, forKey: Key.favourites(accountID))
        favouritesChanged()
    }

    /// An XMLTV address used instead of the provider's guide, or nil.
    func customGuideURL(_ accountID: String) -> URL? {
        defaults.string(forKey: Key.customGuideURL(accountID)).flatMap(URL.init(string:))
    }

    func setCustomGuideURL(_ url: URL?, accountID: String) {
        if let url { defaults.set(url.absoluteString, forKey: Key.customGuideURL(accountID)) }
        else { defaults.removeObject(forKey: Key.customGuideURL(accountID)) }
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
        favouritesChanged()
    }

    /// Bumped by every change to any account's favourites (the guide, the
    /// player, Settings), so a copy kept in memory knows to read them again.
    var favouritesGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return generation
    }

    private var generation = 0

    private func favouritesChanged() {
        lock.lock(); defer { lock.unlock() }
        generation += 1
    }

    func lockedCategories(_ accountID: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Key.lockedCategories(accountID)) ?? [])
    }

    func setLockedCategories(_ ids: Set<String>, accountID: String) {
        defaults.set(ids.sorted(), forKey: Key.lockedCategories(accountID))
    }

    /// The user's names for the provider's categories, by category id.
    func categoryNames(_ accountID: String) -> [String: String] {
        defaults.dictionary(forKey: Key.categoryNames(accountID)) as? [String: String] ?? [:]
    }

    /// The category's name as the guide shows it: the user's, else the provider's.
    func displayName(of category: LiveTVCategory) -> String {
        categoryNames(category.accountID)[category.id] ?? category.name
    }

    /// Renames a category; an empty name restores the provider's.
    func setCategoryName(_ name: String?, categoryID: String, accountID: String) {
        var stored = categoryNames(accountID)
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        stored[categoryID] = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        if stored.isEmpty { defaults.removeObject(forKey: Key.categoryNames(accountID)) }
        else { defaults.set(stored, forKey: Key.categoryNames(accountID)) }
    }

    /// Renames one of the user's own groups (an empty name keeps the old one).
    func renameCustomGroup(_ groupID: String, to name: String, accountID: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !trimmed.isEmpty else { return }
        var groups = customGroups(accountID)
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].name = trimmed
        setCustomGroups(groups, accountID: accountID)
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

    /// Forgets what's kept in memory after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        lock.lock(); defer { lock.unlock() }
        cachedAccounts = nil
        generation += 1
    }

    private func mutate(_ change: (inout [LiveTVAccount]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var list = decodeAccounts()
        change(&list)
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Key.accounts) }
        cachedAccounts = nil
    }
}
#endif
