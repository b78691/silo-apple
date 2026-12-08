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
        let total = (try? await store.channelCount(accountID: accountID)) ?? 0
        var result = [
            LiveTVGuideCategory(kind: .favourites, name: LiveTVText.favourites,
                                count: accounts.favourites(accountID).count, isLocked: false),
            LiveTVGuideCategory(kind: .all, name: LiveTVText.allChannels, count: total, isLocked: false),
        ]
        for category in provider where !hidden.contains(category.id) {
            let isLocked = locked.contains(category.id)
            if isLocked && settings.hideLockedGroups { continue }
            result.append(LiveTVGuideCategory(kind: .provider(category.id), name: category.name,
                                              count: category.channelCount, isLocked: isLocked))
        }
        return result
    }

    func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] {
        guard !category.isLocked else { return [] }
        switch category.kind {
        case .favourites:
            return (try? await store.channels(accountID: accountID, streamIDs: accounts.favourites(accountID))) ?? []
        case .all:
            return (try? await store.allChannels(accountID: accountID)) ?? []
        case .provider(let id):
            return (try? await store.channels(accountID: accountID, categoryID: id)) ?? []
        }
    }

    func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] {
        (try? await store.programmes(accountID: accountID, channelKeys: channels.map(\.guideKey), from: from, to: to)) ?? [:]
    }

    func isFavourite(_ channel: LiveTVChannel) -> Bool {
        accounts.favourites(accountID).contains(channel.streamID)
    }

    func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {
        accounts.setFavourite(channel.streamID, value, accountID: accountID)
    }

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
/// in memory and in the Live TV defaults suite, capped in size.
final class LiveTVFormatMemory: @unchecked Sendable {
    static let shared = LiveTVFormatMemory()

    private let defaults: UserDefaults
    private let lock = NSLock()
    private let key = "livetv.lastFormats"
    private let capacity = 300

    init(settings: LiveTVSettings = .shared) { defaults = settings.defaults }

    func format(accountID: String, streamID: Int) -> (video: String?, audio: String?) {
        lock.lock(); defer { lock.unlock() }
        let entry = (defaults.dictionary(forKey: key)?["\(accountID)#\(streamID)"] as? [String]) ?? []
        return (entry.first.flatMap { $0.isEmpty ? nil : $0 }, entry.dropFirst().first.flatMap { $0.isEmpty ? nil : $0 })
    }

    func remember(accountID: String, streamID: Int, video: String?, audio: String?) {
        lock.lock(); defer { lock.unlock() }
        var all = defaults.dictionary(forKey: key) ?? [:]
        all["\(accountID)#\(streamID)"] = [video ?? "", audio ?? ""]
        if all.count > capacity { all.removeValue(forKey: all.keys.first!) }
        defaults.set(all, forKey: key)
    }
}
#endif
