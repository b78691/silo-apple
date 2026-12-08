#if os(tvOS)
import Foundation

/// Live TV preferences. Stored in their own `UserDefaults` suite, every key
/// prefixed `livetv.`, so nothing here can touch Silo's own settings.
final class LiveTVSettings: @unchecked Sendable {
    static let suiteName = "org.silo.livetv"
    static let shared = LiveTVSettings()

    let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: LiveTVSettings.suiteName) ?? .standard) {
        self.defaults = defaults
    }

    enum Key {
        static let channelRefreshHours = "livetv.channelRefreshHours"
        static let epgRefreshHours = "livetv.epgRefreshHours"
        static let epgPastDays = "livetv.epgPastDays"
        static let epgFutureDays = "livetv.epgFutureDays"
        static let epgTimeOffsetMinutes = "livetv.epgTimeOffsetMinutes"
        static let userAgent = "livetv.userAgent"
        static let syncOnLaunch = "livetv.syncOnLaunch"
        static let streamFormat = "livetv.streamFormat"
        static let dvrWindowSeconds = "livetv.dvrWindowSeconds"
        static let largeBuffer = "livetv.largeBuffer"
        static let autoReconnect = "livetv.autoReconnect"
        static let trueHDAtmos = "livetv.trueHDAtmos"
        static let showStatsHUD = "livetv.showStatsHUD"
        static let hideLockedGroups = "livetv.hideLockedGroups"
        static let lockAdultGroups = "livetv.lockAdultGroups"
    }

    static let minimumRefreshHours = 6
    static let epgRefreshChoices = [6, 12, 24]
    static let defaultUserAgent = "Silo/1.0"

    /// Hours between channel-list refreshes. Never below 6.
    var channelRefreshHours: Int {
        get { max(int(Key.channelRefreshHours, default: 12), Self.minimumRefreshHours) }
        set { defaults.set(max(newValue, Self.minimumRefreshHours), forKey: Key.channelRefreshHours) }
    }

    /// Hours between guide refreshes: 6, 12 or 24.
    var epgRefreshHours: Int {
        get {
            let value = int(Key.epgRefreshHours, default: 12)
            return Self.epgRefreshChoices.contains(value) ? value : 12
        }
        set {
            defaults.set(Self.epgRefreshChoices.contains(newValue) ? newValue : 12, forKey: Key.epgRefreshHours)
        }
    }

    /// Days of past listings kept (catch-up and "started before" cells).
    var epgPastDays: Int {
        get { min(max(int(Key.epgPastDays, default: 1), 0), 7) }
        set { defaults.set(min(max(newValue, 0), 7), forKey: Key.epgPastDays) }
    }

    /// Days of future listings kept.
    var epgFutureDays: Int {
        get { min(max(int(Key.epgFutureDays, default: 3), 1), 14) }
        set { defaults.set(min(max(newValue, 1), 14), forKey: Key.epgFutureDays) }
    }

    /// Correction for providers whose XMLTV is off by whole hours.
    var epgTimeOffsetMinutes: Int {
        get { min(max(int(Key.epgTimeOffsetMinutes, default: 0), -720), 720) }
        set { defaults.set(min(max(newValue, -720), 720), forKey: Key.epgTimeOffsetMinutes) }
    }

    var userAgent: String {
        get {
            let value = defaults.string(forKey: Key.userAgent)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (value?.isEmpty ?? true) ? Self.defaultUserAgent : value!
        }
        set { defaults.set(newValue, forKey: Key.userAgent) }
    }

    var syncOnLaunch: Bool {
        get { bool(Key.syncOnLaunch, default: true) }
        set { defaults.set(newValue, forKey: Key.syncOnLaunch) }
    }

    var streamFormat: XtreamLiveFormat {
        get { defaults.string(forKey: Key.streamFormat).flatMap(XtreamLiveFormat.init(rawValue:)) ?? .hls }
        set { defaults.set(newValue.rawValue, forKey: Key.streamFormat) }
    }

    /// DVR rewind window for live channels.
    var dvrWindowSeconds: Int {
        get { min(max(int(Key.dvrWindowSeconds, default: 1800), 0), 4 * 3600) }
        set { defaults.set(min(max(newValue, 0), 4 * 3600), forKey: Key.dvrWindowSeconds) }
    }

    var largeBuffer: Bool {
        get { bool(Key.largeBuffer, default: false) }
        set { defaults.set(newValue, forKey: Key.largeBuffer) }
    }

    var autoReconnect: Bool {
        get { bool(Key.autoReconnect, default: true) }
        set { defaults.set(newValue, forKey: Key.autoReconnect) }
    }

    var trueHDAtmos: Bool {
        get { bool(Key.trueHDAtmos, default: true) }
        set { defaults.set(newValue, forKey: Key.trueHDAtmos) }
    }

    var showStatsHUD: Bool {
        get { bool(Key.showStatsHUD, default: false) }
        set { defaults.set(newValue, forKey: Key.showStatsHUD) }
    }

    var lockAdultGroups: Bool {
        get { bool(Key.lockAdultGroups, default: true) }
        set { defaults.set(newValue, forKey: Key.lockAdultGroups) }
    }

    /// Locked groups are hidden (true) or shown blurred behind a padlock.
    var hideLockedGroups: Bool {
        get { bool(Key.hideLockedGroups, default: false) }
        set { defaults.set(newValue, forKey: Key.hideLockedGroups) }
    }

    private func int(_ key: String, default value: Int) -> Int {
        defaults.object(forKey: key) == nil ? value : defaults.integer(forKey: key)
    }

    private func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }
}
#endif
