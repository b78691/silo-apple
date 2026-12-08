#if os(tvOS)
import Foundation

/// A row of the Categories sidebar.
struct LiveTVGuideCategory: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case favourites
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
    func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel]
    func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]]
    func isFavourite(_ channel: LiveTVChannel) -> Bool
    func setFavourite(_ channel: LiveTVChannel, _ value: Bool)
    /// The video and audio format last seen on the channel, e.g. ("1080P",
    /// "AAC STEREO"), as reported by the player. Nil until it has played.
    func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?)
}

final class LiveTVStoreGuideSource: LiveTVGuideSource, @unchecked Sendable {
    let accountID: String
    private let store: LiveTVStore
    private let accounts: LiveTVAccountStore
    private let settings: LiveTVSettings

    init(accountID: String, store: LiveTVStore = .shared, accounts: LiveTVAccountStore = .shared,
         settings: LiveTVSettings = .shared) {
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
        var locked = accounts.lockedCategories(accountID)
        if settings.lockAdultGroups {
            for category in provider where Self.looksAdult(category.name) { locked.insert(category.id) }
        }
        var counts = Dictionary(provider.map { ($0.id, $0.channelCount) }, uniquingKeysWith: { first, _ in first })
        var total = (try? await store.channelCount(accountID: accountID)) ?? 0
        var favourites = accounts.favourites(accountID).count
        if settings.hideChannelsWithoutGuide {
            // Count only what the rows will show.
            let all = (try? await store.allChannels(accountID: accountID)) ?? []
            let shown = await withGuide(all)
            counts = Dictionary(grouping: shown, by: { $0.categoryID ?? "" }).mapValues(\.count)
            total = shown.count
            let shownIDs = Set(shown.map(\.streamID))
            favourites = accounts.favourites(accountID).filter { shownIDs.contains($0) }.count
        }
        var result = [
            LiveTVGuideCategory(kind: .favourites, name: LiveTVText.favourites, count: favourites, isLocked: false),
            LiveTVGuideCategory(kind: .all, name: LiveTVText.allChannels, count: total, isLocked: false),
        ]
        for category in provider where !hidden.contains(category.id) {
            let isLocked = locked.contains(category.id)
            if isLocked && settings.hideLockedGroups { continue }
            result.append(LiveTVGuideCategory(kind: .provider(category.id), name: category.name,
                                              count: counts[category.id] ?? 0, isLocked: isLocked))
        }
        return result
    }

    /// A group's rows, with the Channels settings applied: hide channels
    /// without listings, sort, and number.
    func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] {
        guard !category.isLocked else { return [] }
        var list: [LiveTVChannel]
        switch category.kind {
        case .favourites:
            list = (try? await store.channels(accountID: accountID, streamIDs: accounts.favourites(accountID))) ?? []
        case .all:
            list = (try? await store.allChannels(accountID: accountID)) ?? []
        case .provider(let id):
            list = (try? await store.channels(accountID: accountID, categoryID: id)) ?? []
        }
        if settings.hideChannelsWithoutGuide { list = await withGuide(list) }
        return Self.arranged(list, order: settings.channelOrder, numbering: settings.channelNumbering)
    }

    /// Sorts by the Channel order setting ("Provider" keeps the provider's
    /// order, and favourites the order they were added in) and renumbers 1…n
    /// for Sequential numbering.
    static func arranged(_ channels: [LiveTVChannel], order: LiveTVSettings.ChannelOrder,
                         numbering: LiveTVSettings.ChannelNumbering) -> [LiveTVChannel] {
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

    private func withGuide(_ channels: [LiveTVChannel]) async -> [LiveTVChannel] {
        let keys = Set(channels.map(\.guideKey))
        guard let covered = try? await store.keysWithListings(accountID: accountID, keys: keys) else { return channels }
        return channels.filter { covered.contains($0.guideKey) }
    }

    func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] {
        (try? await store.programmes(accountID: accountID, channelKeys: channels.map(\.guideKey), from: from, to: to)) ?? [:]
    }

    /// Asked on every hero redraw, so kept as a set in memory.
    func isFavourite(_ channel: LiveTVChannel) -> Bool {
        favouritesLock.lock(); defer { favouritesLock.unlock() }
        if favouriteIDs == nil { favouriteIDs = Set(accounts.favourites(accountID)) }
        return favouriteIDs?.contains(channel.streamID) == true
    }

    func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {
        accounts.setFavourite(channel.streamID, value, accountID: accountID)
        favouritesLock.lock(); defer { favouritesLock.unlock() }
        favouriteIDs = nil
    }

    private let favouritesLock = NSLock()
    private var favouriteIDs: Set<Int>?

    func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?) {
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

    init(settings: LiveTVSettings = .shared) { defaults = settings.defaults }

    private func all() -> [String: [String]] {
        if let cache { return cache }
        let loaded = (defaults.dictionary(forKey: key) as? [String: [String]]) ?? [:]
        cache = loaded
        return loaded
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
