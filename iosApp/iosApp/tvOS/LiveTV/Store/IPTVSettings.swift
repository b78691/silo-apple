#if os(tvOS)
import Foundation

/// Live TV preferences. Stored in their own `UserDefaults` suite, every key
/// prefixed `livetv.`, so nothing here can touch Silo's own settings.
final class IPTVSettings: @unchecked Sendable {
    static let suiteName = "org.silo.livetv"
    /// Everything in Live TV reads its choices through this, so a fresh
    /// install is filled from the Keychain copy before the first read, and
    /// every change after is copied there (`LiveTVBackup`).
    static let shared: IPTVSettings = {
        let settings = IPTVSettings()
        LiveTVBackup.shared.attach(settings.defaults)
        return settings
    }()

    let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: IPTVSettings.suiteName) ?? .standard) {
        self.defaults = defaults
    }

    enum Key {
        static let channelRefreshHours = "livetv.channelRefreshHours"
        static let autoUpdateChannels = "livetv.autoUpdateChannels"
        static let epgRefreshHours = "livetv.epgRefreshHours"
        static let epgPastDays = "livetv.epgPastDays"
        static let epgFutureDays = "livetv.epgFutureDays"
        static let epgTimeOffsetMinutes = "livetv.epgTimeOffsetMinutes"
        static let userAgent = "livetv.userAgent"
        static let syncOnLaunch = "livetv.syncOnLaunch"
        static let streamFormat = "livetv.streamFormat"
        static let dvrWindowSeconds = "livetv.dvrWindowSeconds"
        static let largeBuffer = "livetv.largeBuffer"
        static let bufferSize = "livetv.bufferSize"
        static let autoReconnect = "livetv.autoReconnect"
        static let autoBackup = "livetv.autoBackup"
        static let trueHDAtmos = "livetv.trueHDAtmos"
        static let showStatsHUD = "livetv.showStatsHUD"
        static let hideLockedGroups = "livetv.hideLockedGroups"
        static let lockAdultGroups = "livetv.lockAdultGroups"
    }

    static let minimumRefreshHours = 6
    static let epgRefreshChoices = [6, 12, 24]
    /// Settings › Accounts › Update every.
    static let channelRefreshChoices = [6, 12, 24, 48, 72]
    static let defaultUserAgent = "Silo/1.0"

    /// Hours between channel-list refreshes (24 unless chosen). Never below 6.
    var channelRefreshHours: Int {
        get { max(int(Key.channelRefreshHours, default: 24), Self.minimumRefreshHours) }
        set { defaults.set(max(newValue, Self.minimumRefreshHours), forKey: Key.channelRefreshHours) }
    }

    /// Channel lists are fetched again every `channelRefreshHours` while
    /// Live TV is open. Off: only when an account has none yet, or by
    /// Refresh Now. On unless turned off.
    var autoUpdateChannels: Bool {
        get { bool(Key.autoUpdateChannels, default: true) }
        set { defaults.set(newValue, forKey: Key.autoUpdateChannels) }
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

    /// Days of past listings kept (the guide scrolls back two days for
    /// catch-up; "started before" cells).
    var epgPastDays: Int {
        get { min(max(int(Key.epgPastDays, default: 2), 0), 7) }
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
        get { defaults.string(forKey: Key.streamFormat).flatMap(XtreamLiveFormat.init(rawValue:)) ?? .mpegTS }
        set { defaults.set(newValue.rawValue, forKey: Key.streamFormat) }
    }

    /// DVR rewind window for live channels.
    var dvrWindowSeconds: Int {
        get { min(max(int(Key.dvrWindowSeconds, default: 1800), 0), 4 * 3600) }
        set { defaults.set(min(max(newValue, 0), 4 * 3600), forKey: Key.dvrWindowSeconds) }
    }

    static let networkBufferChoices = [0, 3, 5, 10]

    /// Seconds kept between the playhead and the live edge, as a cushion for
    /// unsteady connections (AetherEngine `liveEdgeCushionSeconds`). 0 = off.
    var networkBufferSeconds: Int {
        get {
            let value = int("livetv.networkBufferSeconds", default: 0)
            return Self.networkBufferChoices.contains(value) ? value : 0
        }
        set {
            defaults.set(Self.networkBufferChoices.contains(newValue) ? newValue : 0, forKey: "livetv.networkBufferSeconds")
        }
    }

    /// How far behind live the player runs (Settings › Stream › Buffer size).
    /// Saved under its own key; a setup from before Zero existed keeps its
    /// Normal / Large choice from `livetv.largeBuffer`.
    var bufferSize: LiveTVBufferSize {
        get {
            if let raw = defaults.string(forKey: Key.bufferSize), let size = LiveTVBufferSize(rawValue: raw) {
                return size
            }
            return bool(Key.largeBuffer, default: false) ? .large : .normal
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.bufferSize)
            defaults.set(newValue == .large, forKey: Key.largeBuffer)
        }
    }

    /// Large buffer on. Setting it false picks Normal.
    var largeBuffer: Bool {
        get { bufferSize == .large }
        set { bufferSize = newValue ? .large : .normal }
    }

    var autoReconnect: Bool {
        get { bool(Key.autoReconnect, default: true) }
        set { defaults.set(newValue, forKey: Key.autoReconnect) }
    }

    /// A channel that doesn't play switches to another version of it by
    /// itself. Off by default: the player offers a choice instead.
    var autoBackup: Bool {
        get { bool(Key.autoBackup, default: false) }
        set { defaults.set(newValue, forKey: Key.autoBackup) }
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
        get { bool(Key.hideLockedGroups, default: true) }
        set { defaults.set(newValue, forKey: Key.hideLockedGroups) }
    }

    // MARK: Settings screen extras

    enum ChannelOrder: String, CaseIterable { case provider, name, number }
    enum ChannelNumbering: String, CaseIterable { case provider, sequential }
    /// AetherEngine's choices: hardware (Metal) when available, or software.
    enum Deinterlacing: String, CaseIterable { case auto, software }
    /// Whether the TV switches to each channel's frame rate (and dynamic
    /// range). `auto` follows Match Content in Apple TV Settings; `off`
    /// keeps the TV in the menu's mode, so zapping never blanks the screen.
    enum FrameRateMatching: String, CaseIterable { case auto, off }
    /// What Left and Right on the remote do in the full-screen player, with
    /// the controls hidden (Up and Down always change channel).
    enum PlayerLeftRight: String, CaseIterable {
        /// Left: the channel watched before. Right: the mini guide.
        case previousAndGuide
        /// Left: the mini guide. Right: the channel watched before.
        case guideAndPrevious
        /// Back 10 s, forward 30 s (as the controls' skip buttons).
        case skip
        /// Bring up the controls (as a click does).
        case showControls
    }

    var playerLeftRight: PlayerLeftRight {
        get { defaults.string(forKey: "livetv.playerLeftRight").flatMap(PlayerLeftRight.init(rawValue:)) ?? .previousAndGuide }
        set { defaults.set(newValue.rawValue, forKey: "livetv.playerLeftRight") }
    }

    var frameRateMatching: FrameRateMatching {
        get { defaults.string(forKey: "livetv.frameRateMatching").flatMap(FrameRateMatching.init(rawValue:)) ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "livetv.frameRateMatching") }
    }

    var showCatchUpBadges: Bool {
        get { bool("livetv.showCatchUpBadges", default: true) }
        set { defaults.set(newValue, forKey: "livetv.showCatchUpBadges") }
    }

    var showChannelLogos: Bool {
        get { bool("livetv.showChannelLogos", default: true) }
        set { defaults.set(newValue, forKey: "livetv.showChannelLogos") }
    }

    var hideChannelsWithoutGuide: Bool {
        get { bool("livetv.hideChannelsWithoutGuide", default: false) }
        set { defaults.set(newValue, forKey: "livetv.hideChannelsWithoutGuide") }
    }

    /// What Live TV shows when the app starts it.
    enum Startup: String, CaseIterable {
        /// The guide at the group shown last.
        case guide
        /// The guide at Favourites.
        case favourites
        /// The channel watched last, playing.
        case lastChannel
    }

    var startup: Startup {
        get {
            if let raw = defaults.string(forKey: "livetv.startup"), let value = Startup(rawValue: raw) { return value }
            // The earlier "Open last watched channel" switch.
            return bool("livetv.openLastChannel", default: false) ? .lastChannel : .guide
        }
        set { defaults.set(newValue.rawValue, forKey: "livetv.startup") }
    }

    /// Resting on a channel with no listings asks the provider for that
    /// channel's (one request each, at most once per refresh interval).
    var fillMissingGuide: Bool {
        get { bool("livetv.fillMissingGuide", default: false) }
        set { defaults.set(newValue, forKey: "livetv.fillMissingGuide") }
    }

    /// The guide's preview tile plays the channel the guide rests on.
    var livePreview: Bool {
        get { bool("livetv.livePreview", default: true) }
        set { defaults.set(newValue, forKey: "livetv.livePreview") }
    }

    /// Guide colours (`LiveTVTheme`).
    var guideBackground: LiveTVTheme.Background {
        get { defaults.string(forKey: "livetv.guideBackground").flatMap(LiveTVTheme.Background.init(rawValue:)) ?? .silo }
        set { defaults.set(newValue.rawValue, forKey: "livetv.guideBackground") }
    }

    var guideSelection: LiveTVTheme.Selection {
        get { defaults.string(forKey: "livetv.guideSelection").flatMap(LiveTVTheme.Selection.init(rawValue:)) ?? .white }
        set { defaults.set(newValue.rawValue, forKey: "livetv.guideSelection") }
    }

    var genreColours: LiveTVTheme.GenreColours {
        get { defaults.string(forKey: "livetv.genreColours").flatMap(LiveTVTheme.GenreColours.init(rawValue:)) ?? .bar }
        set { defaults.set(newValue.rawValue, forKey: "livetv.genreColours") }
    }

    var catchUpEnabled: Bool {
        get { bool("livetv.catchUpEnabled", default: true) }
        set { defaults.set(newValue, forKey: "livetv.catchUpEnabled") }
    }

    var channelOrder: ChannelOrder {
        get { defaults.string(forKey: "livetv.channelOrder").flatMap(ChannelOrder.init(rawValue:)) ?? .provider }
        set { defaults.set(newValue.rawValue, forKey: "livetv.channelOrder") }
    }

    var channelNumbering: ChannelNumbering {
        get { defaults.string(forKey: "livetv.channelNumbering").flatMap(ChannelNumbering.init(rawValue:)) ?? .provider }
        set { defaults.set(newValue.rawValue, forKey: "livetv.channelNumbering") }
    }

    var deinterlacing: Deinterlacing {
        get { defaults.string(forKey: "livetv.deinterlacing").flatMap(Deinterlacing.init(rawValue:)) ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "livetv.deinterlacing") }
    }

    /// ISO 639 code, or nil for the stream's default track.
    var preferredAudioLanguage: String? {
        get { defaults.string(forKey: "livetv.preferredAudioLanguage") }
        set { defaults.set(newValue, forKey: "livetv.preferredAudioLanguage") }
    }

    /// A channel name too long for its space scrolls while focused, so all
    /// of it can be read (`LiveTVScrollingText`). On by default.
    var scrollingChannelNames: Bool {
        get { bool("livetv.scrollingChannelNames", default: true) }
        set { defaults.set(newValue, forKey: "livetv.scrollingChannelNames") }
    }

    /// Sports: the country whose channels are listed first (nil until the
    /// viewer has picked one; the hub asks on its first open).
    var sportsCountry: SportsCountry? {
        get { defaults.string(forKey: "livetv.sportsCountry").flatMap(SportsCountry.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: "livetv.sportsCountry") }
    }

    /// Sports: scores hidden everywhere (spoiler-free).
    var sportsHideScores: Bool {
        get { bool("livetv.sportsHideScores", default: false) }
        set { defaults.set(newValue, forKey: "livetv.sportsHideScores") }
    }

    /// Sports: the leagues the viewer hid. They're left out of the hub, the
    /// player's score chip and Live games, and never asked for.
    ///
    /// The leagues in `SportsLeague.offByDefault` count as hidden until the
    /// viewer turns them on (kept in "livetv.sportsShownLeagues"), so adding
    /// leagues never adds requests for viewers who don't follow them.
    var sportsHiddenLeagues: Set<SportsLeague> {
        get {
            let hidden = Set((defaults.stringArray(forKey: "livetv.sportsHiddenLeagues") ?? [])
                .compactMap(SportsLeague.init(rawValue:)))
            let turnedOn = Set((defaults.stringArray(forKey: "livetv.sportsShownLeagues") ?? [])
                .compactMap(SportsLeague.init(rawValue:)))
            return hidden.union(SportsLeague.offByDefault.subtracting(turnedOn))
        }
        set {
            let hidden = newValue.subtracting(SportsLeague.offByDefault)
            if hidden.isEmpty { defaults.removeObject(forKey: "livetv.sportsHiddenLeagues") }
            else { defaults.set(hidden.map(\.rawValue).sorted(), forKey: "livetv.sportsHiddenLeagues") }
            let turnedOn = SportsLeague.offByDefault.subtracting(newValue)
            if turnedOn.isEmpty { defaults.removeObject(forKey: "livetv.sportsShownLeagues") }
            else { defaults.set(turnedOn.map(\.rawValue).sorted(), forKey: "livetv.sportsShownLeagues") }
        }
    }

    /// Sports: "Always watch [league] on…", by league: the channel group's id
    /// (`SportsChannelGroup.id`: country, account and channel name).
    var sportsLeagueChannels: [String: String] {
        get { defaults.dictionary(forKey: "livetv.sportsLeagueChannels") as? [String: String] ?? [:] }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: "livetv.sportsLeagueChannels") }
            else { defaults.set(newValue, forKey: "livetv.sportsLeagueChannels") }
        }
    }

    /// Multiview's saved sets, in the order saved.
    var multiviewSets: [LiveTVMultiviewSet] {
        get {
            guard let data = defaults.data(forKey: "livetv.multiviewSets") else { return [] }
            return (try? JSONDecoder().decode([LiveTVMultiviewSet].self, from: data)) ?? []
        }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: "livetv.multiviewSets") }
            else { defaults.set(try? JSONEncoder().encode(newValue), forKey: "livetv.multiviewSets") }
        }
    }

    /// Sports: the teams the viewer follows (My Teams), in the order followed.
    var sportsFavourites: [SportsFavourite] {
        get {
            guard let data = defaults.data(forKey: "livetv.sportsFavourites") else { return [] }
            return (try? JSONDecoder().decode([SportsFavourite].self, from: data)) ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "livetv.sportsFavourites") }
    }

    /// Sports: the viewer's own TheSportsDB key (nil: the free one), used
    /// only while ESPN is unavailable.
    var sportsDBKey: String? {
        get { defaults.string(forKey: "livetv.sportsDBKey").flatMap { $0.isEmpty ? nil : $0 } }
        set { defaults.set(newValue.flatMap { $0.isEmpty ? nil : $0 }, forKey: "livetv.sportsDBKey") }
    }

    /// Live match stats: the panel on the right or the strip at the bottom.
    var matchStatsLayout: LiveMatchStatsLayout {
        get { defaults.string(forKey: "livetv.matchStatsLayout").flatMap(LiveMatchStatsLayout.init(rawValue:)) ?? .panel }
        set { defaults.set(newValue.rawValue, forKey: "livetv.matchStatsLayout") }
    }

    static let apiSportsIntervalChoices = [0, 30, 60, 120, 300]

    /// Seconds between API-Sports updates; 0 = Auto (today's remaining
    /// requests spread over what's left of the game). ESPN is always once a
    /// minute.
    var apiSportsIntervalSeconds: Int {
        get {
            let value = int("livetv.apiSportsInterval", default: 0)
            return Self.apiSportsIntervalChoices.contains(value) ? value : 0
        }
        set {
            defaults.set(Self.apiSportsIntervalChoices.contains(newValue) ? newValue : 0, forKey: "livetv.apiSportsInterval")
        }
    }

    /// The last known plan and usage of the API-Sports key, so Settings can
    /// show it without asking.
    var apiSportsQuota: APISportsQuota? {
        get {
            defaults.data(forKey: "livetv.apiSportsQuota").flatMap { try? JSONDecoder().decode(APISportsQuota.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "livetv.apiSportsQuota")
        }
    }

    /// The channel last played on each account ("Open last watched channel").
    static func lastChannelKey(_ accountID: String) -> String { "livetv.lastChannel.\(accountID)" }

    func lastChannel(accountID: String) -> Int? {
        defaults.object(forKey: Self.lastChannelKey(accountID)) as? Int
    }

    func setLastChannel(_ streamID: Int, accountID: String) {
        defaults.set(streamID, forKey: Self.lastChannelKey(accountID))
    }

    private func int(_ key: String, default value: Int) -> Int {
        defaults.object(forKey: key) == nil ? value : defaults.integer(forKey: key)
    }

    private func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }
}

/// Live TV buffer size: seconds of video held between the provider and the
/// picture.
enum LiveTVBufferSize: String, CaseIterable, Sendable {
    /// No startup wait and no cushion: as close to live as the stream
    /// allows, at the price of more rebuffering.
    case zero
    /// Fast join (cut at every keyframe), about 4–6 s behind live.
    case normal
    /// ~4 s pieces with 18 s+ held back: steadiest, furthest behind.
    case large
}
#endif
