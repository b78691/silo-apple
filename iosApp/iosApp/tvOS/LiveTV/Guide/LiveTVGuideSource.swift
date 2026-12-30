#if os(tvOS)
import Foundation

/// A row of the Categories sidebar.
struct LiveTVGuideCategory: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case favourites
        /// Channels watched lately, newest first (shown once there is one).
        case recent
        /// A group the user made (`LiveTVCustomGroup.id`).
        case custom(String)
        case all
        case provider(String)
    }

    var kind: Kind
    var name: String
    var count: Int
    var isLocked: Bool

    var id: String {
        switch kind {
        case .favourites: return "★favourites"
        case .recent: return "★recent"
        case .custom(let id): return "★group:\(id)"
        case .all: return "★all"
        case .provider(let id): return id
        }
    }
}

/// What the guide reads. The app uses the cache (`LiveTVStoreGuideSource`);
/// demo mode and previews use fixed data. Every call is local: browsing
/// the guide never reaches the provider.
protocol LiveTVGuideSource: AnyObject, Sendable {
    var accountID: String { get }
    func categories() async -> [LiveTVGuideCategory]
    func channels(in category: LiveTVGuideCategory) async -> [IPTVChannel]
    func programmes(for channels: [IPTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]]
    func isFavourite(_ channel: IPTVChannel) -> Bool
    func setFavourite(_ channel: IPTVChannel, _ value: Bool)
    /// The video and audio format last seen on the channel, e.g. ("1080P",
    /// "AAC STEREO"), as reported by the player. Nil until it has played.
    func lastFormat(of channel: IPTVChannel) -> (video: String?, audio: String?)
    /// Search: channels by name or number, programmes by title.
    func searchChannels(_ text: String, limit: Int) async -> [IPTVChannel]
    func searchProgrammes(_ text: String, now: Date, limit: Int) async -> [(IPTVChannel, LiveTVProgramme)]
    /// The player's number pad.
    func channel(number: Int) async -> IPTVChannel?
    /// Guide keys airing a programme of `genre` at `now` (On now filters).
    func keysAiring(genre: LiveTVGenre, at now: Date) async -> Set<String>
    /// The account's last known status (expiry for the toolbar notice).
    func accountStatus() async -> LiveTVAccountStatus?
    /// Asks the provider for one channel's listings (Fill in missing guide);
    /// true when new listings were stored.
    func fillListings(for channel: IPTVChannel) async -> Bool
    /// Programmes still in the channel's catch-up archive, newest last.
    func archiveListings(for channel: IPTVChannel, now: Date) async -> [LiveTVProgramme]
}

/// Demo and preview sources have nothing to search.
extension LiveTVGuideSource {
    func searchChannels(_ text: String, limit: Int) async -> [IPTVChannel] { [] }
    func searchProgrammes(_ text: String, now: Date, limit: Int) async -> [(IPTVChannel, LiveTVProgramme)] { [] }
    func channel(number: Int) async -> IPTVChannel? { nil }
    func keysAiring(genre: LiveTVGenre, at now: Date) async -> Set<String> { [] }
    func accountStatus() async -> LiveTVAccountStatus? { nil }
    func fillListings(for channel: IPTVChannel) async -> Bool { false }
    func archiveListings(for channel: IPTVChannel, now: Date) async -> [LiveTVProgramme] { [] }
}

final class LiveTVStoreGuideSource: LiveTVGuideSource, @unchecked Sendable {
    let accountID: String
    private let store: IPTVStore
    private let accounts: LiveTVAccountStore
    private let settings: IPTVSettings

    init(accountID: String, store: IPTVStore = .shared, accounts: LiveTVAccountStore = .shared,
         settings: IPTVSettings = .shared) {
        self.accountID = accountID
        self.store = store
        self.accounts = accounts
        self.settings = settings
    }

    func categories() async -> [LiveTVGuideCategory] {
        let provider = LiveTVAccountStore.applyOrder(
            accounts.categoryOrder(accountID),
            to: (try? await store.categories(accountID: accountID)) ?? [],
            id: \.id
        )
        let hidden = accounts.hiddenCategories(accountID)
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let locked = lockedCategoryIDs(provider)
        var counts = Dictionary(provider.map { ($0.id, $0.channelCount) }, uniquingKeysWith: { first, _ in first })
        var total = (try? await store.channelCount(accountID: accountID)) ?? 0
        if settings.hideChannelsWithoutGuide || !locked.isEmpty || settings.lockAdultGroups || !hiddenChannels.isEmpty {
            // Count only what the rows will show: hidden channels and those
            // without listings left out, locked ones kept out of All Channels.
            var all = ((try? await store.allChannels(accountID: accountID)) ?? [])
                .filter { !hiddenChannels.contains($0.streamID) }
            if settings.hideChannelsWithoutGuide { all = await withGuide(all) }
            counts = Dictionary(grouping: all, by: { $0.categoryID ?? "" }).mapValues(\.count)
            total = all.filter { !isLocked($0, locked) }.count
        }
        let favourites = await channels(streamIDs: accounts.favourites(accountID), locked: locked).count
        let recent = await channels(streamIDs: accounts.recentChannels(accountID), locked: locked).count
        var result = [
            LiveTVGuideCategory(kind: .favourites, name: LiveTVText.favourites, count: favourites, isLocked: false),
        ]
        if recent > 0 {
            result.append(LiveTVGuideCategory(kind: .recent, name: LiveTVText.recent, count: recent, isLocked: false))
        }
        for group in accounts.customGroups(accountID) {
            let count = await channels(streamIDs: group.streamIDs, locked: locked).count
            result.append(LiveTVGuideCategory(kind: .custom(group.id), name: group.name, count: count, isLocked: false))
        }
        result.append(LiveTVGuideCategory(kind: .all, name: LiveTVText.allChannels, count: total, isLocked: false))
        for category in provider where !hidden.contains(category.id) {
            let isLocked = locked.contains(category.id)
            if isLocked && settings.hideLockedGroups { continue }
            result.append(LiveTVGuideCategory(kind: .provider(category.id), name: accounts.displayName(of: category),
                                              count: counts[category.id] ?? 0, isLocked: isLocked))
        }
        return result
    }

    /// A group's rows, with the Channels settings and the user's edits
    /// applied: hidden channels and (optionally) those without listings
    /// left out, the user's names, the sort and the numbering. Favourites,
    /// Recent, the user's groups and All Channels leave out channels of
    /// locked groups (and adult channels while adult groups are locked), so
    /// a lock can't be walked around.
    func channels(in category: LiveTVGuideCategory) async -> [IPTVChannel] {
        guard !category.isLocked else { return [] }
        var list: [IPTVChannel]
        var order = settings.channelOrder
        switch category.kind {
        case .favourites:
            list = await channels(streamIDs: accounts.favourites(accountID), locked: lockedCategoryIDs())
        case .recent:
            list = await channels(streamIDs: accounts.recentChannels(accountID), locked: lockedCategoryIDs())
            order = .provider // newest first, whatever the sort setting
        case .custom(let id):
            let members = accounts.customGroups(accountID).first { $0.id == id }?.streamIDs ?? []
            list = await channels(streamIDs: members, locked: lockedCategoryIDs())
            order = .provider // the user's own order
        case .all:
            let locked = await lockedCategoryIDs()
            list = ((try? await store.allChannels(accountID: accountID)) ?? []).filter { !isLocked($0, locked) }
        case .provider(let id):
            list = (try? await store.channels(accountID: accountID, categoryID: id)) ?? []
        }
        // The user's own channel order for this category wins over the sort.
        let custom = Self.channelOrderKey(category).map { accounts.channelOrder(accountID, categoryID: $0) } ?? []
        if !custom.isEmpty {
            list = LiveTVAccountStore.applyOrder(custom.map(String.init), to: list, id: { String($0.streamID) })
            order = .provider
        }
        let hiddenChannels = accounts.hiddenChannels(accountID)
        if !hiddenChannels.isEmpty { list.removeAll { hiddenChannels.contains($0.streamID) } }
        if settings.hideChannelsWithoutGuide { list = await withGuide(list) }
        return numbered(Self.arranged(renamed(list), order: order, numbering: settings.channelNumbering))
    }

    /// Where a category's own channel order is kept (provider categories and
    /// All Channels; Favourites and the user's groups keep theirs in their
    /// own lists; Recent is always newest first).
    static func channelOrderKey(_ category: LiveTVGuideCategory) -> String? {
        switch category.kind {
        case .provider(let id): return id
        case .all: return "★all"
        case .favourites, .recent, .custom: return nil
        }
    }

    /// The user's channel numbers in place of the provider's (or the
    /// sequential ones).
    private func numbered(_ list: [IPTVChannel]) -> [IPTVChannel] {
        let numbers = accounts.channelNumbers(accountID)
        guard !numbers.isEmpty else { return list }
        return list.map { channel in
            var channel = channel
            if let number = numbers[channel.streamID] { channel.number = number }
            return channel
        }
    }

    /// Channels by id in that order, locked and hidden ones left out.
    private func channels(streamIDs: [Int], locked: Set<String>) async -> [IPTVChannel] {
        guard !streamIDs.isEmpty else { return [] }
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let list = (try? await store.channels(accountID: accountID, streamIDs: streamIDs)) ?? []
        return list.filter { !isLocked($0, locked) && !hiddenChannels.contains($0.streamID) }
    }

    /// The user's names (and numbers) in place of the provider's.
    private func renamed(_ list: [IPTVChannel]) -> [IPTVChannel] {
        let names = accounts.channelNames(accountID)
        let numbers = accounts.channelNumbers(accountID)
        guard !names.isEmpty || !numbers.isEmpty else { return list }
        return list.map { channel in
            var channel = channel
            if let name = names[channel.streamID] { channel.name = name }
            if let number = numbers[channel.streamID] { channel.number = number }
            return channel
        }
    }

    /// Channels whose name matches `text` (the user's names included),
    /// locked and hidden ones left out. For Search.
    func searchChannels(_ text: String, limit: Int = 40) async -> [IPTVChannel] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let locked = await lockedCategoryIDs()
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let all = renamed((try? await store.allChannels(accountID: accountID)) ?? [])
        var result: [IPTVChannel] = []
        for channel in all where !isLocked(channel, locked) && !hiddenChannels.contains(channel.streamID) {
            if channel.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || String(channel.number) == query {
                result.append(channel)
                if result.count >= limit { break }
            }
        }
        return result
    }

    /// Every channel the guide can show (locked and hidden ones left out, the
    /// user's names applied) with its provider group's name. For Sports.
    func visibleChannelsWithGroups() async -> [(channel: IPTVChannel, group: String?)] {
        let categories = (try? await store.categories(accountID: accountID)) ?? []
        let locked = lockedCategoryIDs(categories)
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let names = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return renamed((try? await store.allChannels(accountID: accountID)) ?? [])
            .filter { !isLocked($0, locked) && !hiddenChannels.contains($0.streamID) }
            .map { ($0, $0.categoryID.flatMap { names[$0] }) }
    }

    /// Every channel the guide can show, with the provider's own name kept
    /// beside the user's. For finding other versions of a channel.
    func versionCandidates(accountName: String) async -> [IPTVChannelVersions.Candidate] {
        let categories = (try? await store.categories(accountID: accountID)) ?? []
        let locked = lockedCategoryIDs(categories)
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let groups = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let all = ((try? await store.allChannels(accountID: accountID)) ?? [])
            .filter { !isLocked($0, locked) && !hiddenChannels.contains($0.streamID) }
        return zip(all, renamed(all)).map { provider, shown in
            IPTVChannelVersions.Candidate(channel: shown, providerChannelName: provider.name,
                                          group: provider.categoryID.flatMap { groups[$0] }, accountName: accountName)
        }
    }

    /// Programmes whose title matches `text` that are airing, coming up, or
    /// can still be replayed, with their channels. For Search.
    func searchProgrammes(_ text: String, now: Date, limit: Int = 60) async -> [(IPTVChannel, LiveTVProgramme)] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }
        let locked = await lockedCategoryIDs()
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let since = now.addingTimeInterval(-TimeInterval(settings.epgPastDays) * 86_400)
        let found = (try? await store.searchProgrammes(accountID: accountID, title: query, from: since, now: now,
                                                       limit: limit * 2)) ?? []
        var result: [(IPTVChannel, LiveTVProgramme)] = []
        for (channel, programme) in found where !isLocked(channel, locked) && !hiddenChannels.contains(channel.streamID) {
            guard let channel = renamed([channel]).first else { continue }
            result.append((channel, programme))
            if result.count >= limit { break }
        }
        return result
    }

    func keysAiring(genre: LiveTVGenre, at now: Date) async -> Set<String> {
        (try? await store.keysAiring(accountID: accountID, genre: genre, at: now)) ?? []
    }

    func accountStatus() async -> LiveTVAccountStatus? {
        try? await store.status(for: accountID)
    }

    func fillListings(for channel: IPTVChannel) async -> Bool {
        await LiveTVGuideFallback.shared.channelFocused(channel)
    }

    func archiveListings(for channel: IPTVChannel, now: Date) async -> [LiveTVProgramme] {
        await LiveTVArchiveListings.shared.listings(for: channel, now: now, store: store, accounts: accounts,
                                                    settings: settings)
    }

    /// A channel by its number (the user's number where they set one, else
    /// the provider's), for the player's number pad.
    func channel(number: Int) async -> IPTVChannel? {
        let locked = await lockedCategoryIDs()
        let hiddenChannels = accounts.hiddenChannels(accountID)
        let numbers = accounts.channelNumbers(accountID)
        let all = ((try? await store.allChannels(accountID: accountID)) ?? [])
            .filter { !isLocked($0, locked) && !hiddenChannels.contains($0.streamID) }
        if let streamID = numbers.first(where: { $0.value == number })?.key,
           let channel = all.first(where: { $0.streamID == streamID }) {
            return renamed([channel]).first
        }
        // A channel given another number no longer answers to its own.
        return renamed(all.filter { $0.number == number && numbers[$0.streamID] == nil }).first
    }

    /// Every channel's own (provider) number, by stream id: for Channel Number's swap.
    func providerNumbers() async -> [Int: Int] {
        let all = (try? await store.allChannels(accountID: accountID)) ?? []
        return Dictionary(all.map { ($0.streamID, $0.number) }, uniquingKeysWith: { first, _ in first })
    }

    /// Locked groups: the user's, plus adult groups by name while that lock is on.
    private func lockedCategoryIDs(_ provider: [LiveTVCategory]) -> Set<String> {
        var locked = accounts.lockedCategories(accountID)
        if settings.lockAdultGroups {
            for category in provider where Self.looksAdult(category.name) { locked.insert(category.id) }
        }
        return locked
    }

    private func lockedCategoryIDs() async -> Set<String> {
        guard settings.lockAdultGroups else { return accounts.lockedCategories(accountID) }
        return lockedCategoryIDs((try? await store.categories(accountID: accountID)) ?? [])
    }

    private func isLocked(_ channel: IPTVChannel, _ locked: Set<String>) -> Bool {
        if settings.lockAdultGroups && channel.isAdult { return true }
        return channel.categoryID.map(locked.contains) ?? false
    }

    /// Sorts by the Channel order setting ("Provider" keeps the provider's
    /// order, and favourites the order they were added in) and renumbers 1…n
    /// for Sequential numbering.
    static func arranged(_ channels: [IPTVChannel], order: IPTVSettings.ChannelOrder,
                         numbering: IPTVSettings.ChannelNumbering) -> [IPTVChannel] {
        var list = channels
        switch order {
        case .provider:
            break
        case .number:
            list.sort { $0.number != $1.number ? $0.number < $1.number : $0.streamID < $1.streamID }
        case .name:
            let names = Dictionary(list.map { ($0.streamID, LiveTVChannelStyle.displayName($0.name)) },
                                   uniquingKeysWith: { first, _ in first })
            list.sort { a, b in
                let result = (names[a.streamID] ?? a.name).localizedStandardCompare(names[b.streamID] ?? b.name)
                return result == .orderedSame ? a.streamID < b.streamID : result == .orderedAscending
            }
        }
        if numbering == .sequential {
            for index in list.indices { list[index].number = index + 1 }
        }
        return list
    }

    private func withGuide(_ channels: [IPTVChannel]) async -> [IPTVChannel] {
        let keys = Set(channels.map(\.guideKey))
        guard let covered = try? await store.keysWithListings(accountID: accountID, keys: keys) else { return channels }
        return channels.filter { covered.contains($0.guideKey) }
    }

    func programmes(for channels: [IPTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] {
        (try? await store.programmes(accountID: accountID, channelKeys: channels.map(\.guideKey), from: from, to: to)) ?? [:]
    }

    /// Asked on every hero redraw, so kept as a set in memory.
    /// Read again whenever the favourites change anywhere (the player's
    /// button, Settings › Favourites order), not only through this source.
    func isFavourite(_ channel: IPTVChannel) -> Bool {
        let generation = accounts.favouritesGeneration
        favouritesLock.lock(); defer { favouritesLock.unlock() }
        if favouriteIDs == nil || favouritesGeneration != generation {
            favouriteIDs = Set(accounts.favourites(accountID))
            favouritesGeneration = generation
        }
        return favouriteIDs?.contains(channel.streamID) == true
    }

    func setFavourite(_ channel: IPTVChannel, _ value: Bool) {
        accounts.setFavourite(channel.streamID, value, accountID: accountID)
    }

    private let favouritesLock = NSLock()
    private var favouriteIDs: Set<Int>?
    private var favouritesGeneration = -1

    func lastFormat(of channel: IPTVChannel) -> (video: String?, audio: String?) {
        LiveTVFormatMemory.shared.format(accountID: accountID, streamID: channel.streamID)
    }

    /// Provider groups that are adult by name ("Adult", "XXX", "18+").
    static func looksAdult(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return ["adult", "xxx", "18+", "porn"].contains { lowered.contains($0) }
    }
}

/// The last video/audio format the player reported per channel, so the guide
/// can show real badges (`2160P HDR10`, `AAC STEREO`) without guessing. Kept
/// in memory and in the Live TV defaults suite, capped in size; read on
/// every hero redraw, so reads never touch `UserDefaults`.
final class LiveTVFormatMemory: @unchecked Sendable {
    static let shared = LiveTVFormatMemory()

    private let defaults: UserDefaults
    private let lock = NSLock()
    private let key = "livetv.lastFormats"
    private let capacity = 300
    private var cache: [String: [String]]?

    init(settings: IPTVSettings = .shared) { defaults = settings.defaults }

    private func all() -> [String: [String]] {
        if let cache { return cache }
        let loaded = (defaults.dictionary(forKey: key) as? [String: [String]]) ?? [:]
        cache = loaded
        return loaded
    }

    /// Forgets what's kept in memory after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        lock.lock(); defer { lock.unlock() }
        cache = nil
    }

    func format(accountID: String, streamID: Int) -> (video: String?, audio: String?) {
        lock.lock(); defer { lock.unlock() }
        let entry = all()["\(accountID)#\(streamID)"] ?? []
        return (entry.first.flatMap { $0.isEmpty ? nil : $0 }, entry.dropFirst().first.flatMap { $0.isEmpty ? nil : $0 })
    }

    func remember(accountID: String, streamID: Int, video: String?, audio: String?) {
        lock.lock(); defer { lock.unlock() }
        var entries = all()
        let id = "\(accountID)#\(streamID)"
        let entry = [video ?? "", audio ?? ""]
        guard entries[id] != entry else { return }
        entries[id] = entry
        if entries.count > capacity, let evict = entries.keys.first(where: { $0 != id }) {
            entries.removeValue(forKey: evict)
        }
        cache = entries
        defaults.set(entries, forKey: key)
    }
}
#endif
