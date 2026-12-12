#if os(tvOS)
import Foundation

/// What the player remembers per channel: the audio and subtitle language
/// picked there, and the stream format that worked when the preferred one
/// failed. Kept in memory and in the Live TV defaults suite, capped.
final class LiveTVChannelPrefs: @unchecked Sendable {
    static let shared = LiveTVChannelPrefs()

    struct Entry: Codable, Equatable {
        /// ISO 639 code of the audio track picked on the channel.
        var audioLanguage: String?
        /// Subtitle language picked on the channel; `off` when turned off.
        var subtitleLanguage: String?
        /// The container that played after the preferred one failed.
        var format: String?

        var isEmpty: Bool { audioLanguage == nil && subtitleLanguage == nil && format == nil }
    }

    static let subtitlesOff = "off"
    static let capacity = 500

    private let defaults: UserDefaults
    private let key = "livetv.channelPrefs"
    private let lock = NSLock()
    private var cache: [String: Entry]?
    /// Keys in the order they were last written, oldest first (for the cap).
    private var order: [String] = []

    init(settings: LiveTVSettings = .shared) { defaults = settings.defaults }

    private static func id(_ accountID: String, _ streamID: Int) -> String { "\(accountID)#\(streamID)" }

    private func all() -> [String: Entry] {
        if let cache { return cache }
        var loaded: [String: Entry] = [:]
        if let data = defaults.data(forKey: key),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            loaded = stored
        }
        cache = loaded
        order = Array(loaded.keys)
        return loaded
    }

    func entry(accountID: String, streamID: Int) -> Entry {
        lock.lock(); defer { lock.unlock() }
        return all()[Self.id(accountID, streamID)] ?? Entry()
    }

    func update(accountID: String, streamID: Int, _ change: (inout Entry) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var entries = all()
        let id = Self.id(accountID, streamID)
        var entry = entries[id] ?? Entry()
        change(&entry)
        guard entries[id] != entry else { return }
        entries[id] = entry.isEmpty ? nil : entry
        order.removeAll { $0 == id }
        if !entry.isEmpty { order.append(id) }
        while entries.count > Self.capacity, let oldest = order.first {
            order.removeFirst()
            entries[oldest] = nil
        }
        cache = entries
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }

    /// Forgets what's kept in memory after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        lock.lock(); defer { lock.unlock() }
        cache = nil
        order = []
    }

    /// Forgets an account's channels (the account was removed).
    func removeAccount(_ accountID: String) {
        lock.lock(); defer { lock.unlock() }
        let prefix = "\(accountID)#"
        var entries = all()
        entries = entries.filter { !$0.key.hasPrefix(prefix) }
        order.removeAll { $0.hasPrefix(prefix) }
        cache = entries
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

/// A group of channels the user made ("Football", "Kids"), per account.
struct LiveTVCustomGroup: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Channels in the user's order.
    var streamIDs: [Int]

    /// The guide category id ("★group:…"), never a provider id.
    var categoryID: String { "★group:\(id)" }
}
#endif
