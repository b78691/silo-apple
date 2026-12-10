#if os(tvOS)
import Foundation
import Observation
import os

/// The Sports hub's data: fixtures and scores (`SportsScoreboardClient`,
/// cached by `SportsFixtureCache`) joined to the channels showing them in
/// each account's guide (`SportsMatcher`).
///
/// Shared by the hub, its match page and the player (the score chip and
/// Live games), so opening one after another costs nothing. Fixtures come
/// from the cache first and only stale days are asked for again; live
/// scores refresh once a minute, only while a sports screen is on screen
/// and only for leagues with a game on. Matching reads the guide cache one
/// day at a time and makes no request to any provider.
@MainActor
@Observable
final class SportsCenter {
    static let shared = SportsCenter()

    /// Days ahead the hub lists (the feed is kept from yesterday, US Eastern,
    /// where late US games are filed, to six days ahead: `days(around:)`).
    static let futureDays = 6

    private(set) var fixtures: [SportsFixture] = []
    /// Each fixture's channels, by fixture id (every account's).
    private(set) var groups: [String: [SportsChannelGroup]] = [:]
    private(set) var isLoading = false
    /// Nothing could be loaded and nothing was cached.
    private(set) var failed = false
    /// The viewer's country (nil until picked).
    var country: SportsCountry? {
        didSet { settings.sportsCountry = country }
    }
    var hideScores: Bool {
        didSet { settings.sportsHideScores = hideScores }
    }

    @ObservationIgnored private let settings: LiveTVSettings
    @ObservationIgnored private let client: SportsScoreboardClient
    @ObservationIgnored private let cache: SportsFixtureCache
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var liveClients = 0
    /// Demo mode's fixed fixtures and channels: nothing loads or refreshes.
    @ObservationIgnored private var isDemo = false
    /// The guide revisions the current matches were made from.
    @ObservationIgnored private var matchedRevisions: [String: Int]?
    @ObservationIgnored private var matchedFixtureIDs: Set<String> = []
    /// "account#stream" → ids of the fixtures that channel shows.
    @ObservationIgnored private var channelIndex: [String: [String]] = [:]
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Sports")

    init(settings: LiveTVSettings = .shared, client: SportsScoreboardClient = SportsScoreboardClient(),
         cache: SportsFixtureCache = .shared, clock: @escaping () -> Date = { Date() }) {
        self.settings = settings
        self.client = client
        self.cache = cache
        self.clock = clock
        country = settings.sportsCountry
        hideScores = settings.sportsHideScores
    }

    /// Picks up changes made in Live TV Settings.
    func reloadPreferences() {
        if country != settings.sportsCountry { country = settings.sportsCountry }
        if hideScores != settings.sportsHideScores { hideScores = settings.sportsHideScores }
    }

    // MARK: Loading

    /// Brings fixtures and matches up to date: the cache at once, then the
    /// stale days from the network, then the guide matches if the guide or
    /// the fixtures changed. One load at a time.
    func load(force: Bool = false) async {
        if isDemo { return }
        if let loadTask {
            await loadTask.value
            if !force { return }
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(force: force)
        }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func performLoad(force: Bool) async {
        isLoading = true
        defer { isLoading = false }
        let now = clock()
        let days = Self.days(around: now)
        await cache.prune(keeping: Set(days))

        // 1. What is cached, shown straight away.
        var byKey: [String: (fixtures: [SportsFixture], fetchedAt: Date)] = [:]
        for league in SportsLeague.allCases {
            for day in days {
                if let hit = await cache.cached(league: league, day: day) { byKey["\(league.rawValue)|\(day)"] = hit }
            }
        }
        publish(Self.freshestFirst(byKey.values))

        // 2. Stale days from ESPN, four at a time.
        let stale = SportsLeague.allCases.flatMap { league in
            days.compactMap { day -> (SportsLeague, String)? in
                let hit = byKey["\(league.rawValue)|\(day)"]
                return force || Self.isStale(hit, day: day, now: now) ? (league, day) : nil
            }
        }
        var failures = 0
        for chunk in stride(from: 0, to: stale.count, by: 4).map({ Array(stale[$0..<min($0 + 4, stale.count)]) }) {
            let results = await withTaskGroup(of: (SportsLeague, String, [SportsFixture]?).self) { group in
                for (league, day) in chunk {
                    group.addTask { [client] in
                        (league, day, try? await client.fixtures(league: league, day: day))
                    }
                }
                var out: [(SportsLeague, String, [SportsFixture]?)] = []
                for await r in group { out.append(r) }
                return out
            }
            for (league, day, fetched) in results {
                guard let fetched else { failures += 1; continue }
                await cache.store(fetched, league: league, day: day, at: now)
                byKey["\(league.rawValue)|\(day)"] = (fetched, now)
            }
        }
        if failures > 0 { Self.logger.info("Sports: \(failures) scoreboard request(s) failed") }
        publish(Self.freshestFirst(byKey.values))
        failed = fixtures.isEmpty && failures > 0

        // 3. Channels from the guide.
        await matchIfNeeded(force: force)
    }

    /// Every cached day's fixtures, the most recently fetched day first: a
    /// Formula 1 weekend comes back for each day it has a session, so the
    /// same session can be in two days, and the newer copy must win.
    nonisolated static func freshestFirst(
        _ days: Dictionary<String, (fixtures: [SportsFixture], fetchedAt: Date)>.Values
    ) -> [SportsFixture] {
        days.sorted { $0.fetchedAt > $1.fetchedAt }.flatMap { $0.fixtures }
    }

    private func publish(_ list: [SportsFixture]) {
        var seen = Set<String>()
        fixtures = list.filter { seen.insert($0.id).inserted }.sorted {
            $0.kickoff != $1.kickoff ? $0.kickoff < $1.kickoff : $0.id < $1.id
        }
    }

    /// The feed days to keep: yesterday to six days ahead, US Eastern.
    nonisolated static func days(around now: Date) -> [String] {
        (-1...6).map { SportsScoreboardClient.dayString(now.addingTimeInterval(Double($0) * 86_400)) }
    }

    /// Whether a cached day should be asked for again: today often (more
    /// often with a game on), the days ahead a few times a day, a finished
    /// past day never.
    nonisolated static func isStale(_ hit: (fixtures: [SportsFixture], fetchedAt: Date)?, day: String, now: Date) -> Bool {
        guard let hit else { return true }
        let age = now.timeIntervalSince(hit.fetchedAt)
        let today = SportsScoreboardClient.dayString(now)
        if day < today {
            let settled = hit.fixtures.allSatisfy { $0.state == .finished || $0.state == .postponed }
            return !settled && age > 15 * 60
        }
        if day == today {
            let active = hit.fixtures.contains {
                $0.isLive || ($0.state == .scheduled && $0.kickoff <= now && now.timeIntervalSince($0.kickoff) < 4 * 3600)
            }
            return age > (active ? 60 : 15 * 60)
        }
        return age > 6 * 3600
    }

    // MARK: Live scores

    /// A sports screen came on screen: scores refresh while any is.
    func beginLiveUpdates() {
        liveClients += 1
        guard liveTask == nil else { return }
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.refreshLive()
            }
        }
    }

    func endLiveUpdates() {
        liveClients = max(liveClients - 1, 0)
        guard liveClients == 0 else { return }
        liveTask?.cancel()
        liveTask = nil
    }

    /// Today's (and yesterday's, for late games) scoreboard again, for the
    /// leagues with a game on or due to have started.
    func refreshLive() async {
        guard !isDemo, loadTask == nil else { return }
        let now = clock()
        let active = fixtures.filter {
            $0.isLive || ($0.state == .scheduled && $0.kickoff <= now.addingTimeInterval(120)
                          && now.timeIntervalSince($0.kickoff) < 4 * 3600)
        }
        guard !active.isEmpty else { return }
        let pairs = Set(active.map { "\($0.league.rawValue)|\(SportsScoreboardClient.dayString($0.kickoff))" })
        var updated = fixtures
        for pair in pairs {
            let parts = pair.split(separator: "|").map(String.init)
            guard parts.count == 2, let league = SportsLeague(rawValue: parts[0]),
                  let fresh = try? await client.fixtures(league: league, day: parts[1]) else { continue }
            await cache.store(fresh, league: league, day: parts[1], at: now)
            let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            updated = updated.map { byID[$0.id] ?? $0 }
        }
        publish(updated)
    }

    // MARK: Matching

    /// Matches again when the fixtures or any account's guide changed.
    private func matchIfNeeded(force: Bool) async {
        let accounts = LiveTVAccountStore.shared.accounts
        let revisions = Dictionary(accounts.map { ($0.id, LiveTVSyncMonitor.shared.guideRevision($0.id)) },
                                   uniquingKeysWith: { a, _ in a })
        let ids = Set(fixtures.map(\.id))
        guard force || revisions != matchedRevisions || ids != matchedFixtureIDs else { return }
        var all: [String: [SportsBroadcast]] = [:]
        for account in accounts {
            let found = await Self.match(fixtures: fixtures, accountID: account.id, settings: settings)
            for (id, list) in found { all[id, default: []].append(contentsOf: list) }
        }
        var newGroups: [String: [SportsChannelGroup]] = [:]
        var index: [String: [String]] = [:]
        for (id, list) in all {
            newGroups[id] = SportsChannelGroup.make(list)
            for b in list { index["\(b.channel.accountID)#\(b.channel.streamID)", default: []].append(id) }
        }
        groups = newGroups
        channelIndex = index
        matchedRevisions = revisions
        matchedFixtureIDs = ids
    }

    /// Channel name or group words that say "sport". Only these channels'
    /// listings are read, so a 20,000-channel lineup reads a few hundred.
    nonisolated static let sportsWords = [
        "sport", "espn", "dazn", "bein", "tnt", "nba", "eurosport", "premier", "movistar", "ziggo", "viaplay",
        "fox", "tsn", "peacock", "nbc", "usa network", "optus", "stan", "kayo", "football", "futbol", "futebol",
        "calcio", "fussball", "laliga", "liga", "ligue", "bundesliga", "serie a", "eredivisie", "canal", "match",
        "arena", "ppv", "event", "basket", "nfl", "nhl", "redzone", "hockey", "ncaa", "college", "abc", "cbs",
        "f1", "formula", "motor", "racing", "grand prix",
    ]

    nonisolated static func looksLikeSports(name: String, group: String?) -> Bool {
        let text = SportsText.normalise(name + " " + (group ?? ""))
        return sportsWords.contains { text.contains($0) }
    }

    /// One account's broadcasts, a day of listings at a time.
    private static func match(fixtures: [SportsFixture], accountID: String,
                              settings: LiveTVSettings) async -> [String: [SportsBroadcast]] {
        let source = LiveTVStoreGuideSource(accountID: accountID)
        let visible = await source.visibleChannelsWithGroups()
        let candidates = visible.filter { looksLikeSports(name: $0.channel.name, group: $0.group) }
        guard !candidates.isEmpty, !fixtures.isEmpty else { return [:] }
        var countries: [String: SportsCountry] = [:]
        for c in candidates {
            if let country = SportsCountryDetector.country(channelName: c.channel.name, categoryName: c.group) {
                countries["\(c.channel.streamID)"] = country
            }
        }
        let countryMap = countries
        let channels = candidates.map { $0.channel }
        let keys = Array(Set(channels.map(\.guideKey)))
        let byDay = Dictionary(grouping: fixtures) { Calendar.current.startOfDay(for: $0.kickoff) }
        var result: [String: [SportsBroadcast]] = [:]
        for (_, dayFixtures) in byDay.sorted(by: { $0.key < $1.key }) {
            guard let first = dayFixtures.map(\.kickoff).min(), let last = dayFixtures.map(\.kickoff).max() else { continue }
            let from = first.addingTimeInterval(-SportsMatcher.earliestStart)
            let to = last.addingTimeInterval(3 * 3600)
            let listings = (try? await LiveTVStore.shared.programmes(accountID: accountID, channelKeys: keys,
                                                                       from: from, to: to)) ?? [:]
            let found = await Task.detached(priority: .utility) {
                SportsMatcher.broadcasts(fixtures: dayFixtures, channels: channels, listings: listings) {
                    countryMap["\($0.streamID)"]
                }
            }.value
            for (id, list) in found { result[id, default: []].append(contentsOf: list) }
        }
        return result
    }

    #if DEBUG
    /// Demo mode (screenshots): fixed fixtures and the channels showing
    /// them, with no request to ESPN or the guide.
    func installDemo(fixtures: [SportsFixture], broadcasts: [String: [SportsBroadcast]], country: SportsCountry) {
        isDemo = true
        loadTask?.cancel()
        publish(fixtures)
        var newGroups: [String: [SportsChannelGroup]] = [:]
        var index: [String: [String]] = [:]
        for (id, list) in broadcasts {
            newGroups[id] = SportsChannelGroup.make(list)
            for b in list { index["(b.channel.accountID)#(b.channel.streamID)", default: []].append(id) }
        }
        groups = newGroups
        channelIndex = index
        self.country = country
        hideScores = false
        failed = false
    }
    #endif

    // MARK: Reading

    func fixture(id: String) -> SportsFixture? { fixtures.first { $0.id == id } }

    func channelGroups(for fixture: SportsFixture) -> [SportsChannelGroup] { groups[fixture.id] ?? [] }

    /// Channel groups by country, the viewer's first.
    func countries(for fixture: SportsFixture) -> [(SportsCountry?, [SportsChannelGroup])] {
        SportsChannelGroup.ordered(channelGroups(for: fixture), first: country)
    }

    /// The channel to play for a fixture: the best in the viewer's country,
    /// else the best anywhere.
    func bestGroup(for fixture: SportsFixture) -> SportsChannelGroup? {
        countries(for: fixture).first?.1.first
    }

    /// Every channel showing the fixture, best first: Up/Down in the player
    /// moves between them.
    func lineup(for fixture: SportsFixture) -> [LiveTVChannel] {
        countries(for: fixture).flatMap { $0.1.map(\.primary.channel) }
    }

    /// The game on `channel` now, if it is showing one that is live.
    func liveFixture(on channel: LiveTVChannel) -> SportsFixture? {
        let ids = channelIndex["\(channel.accountID)#\(channel.streamID)"] ?? []
        return ids.compactMap(fixture(id:)).first { $0.isLive }
    }

    /// Live games with a channel, and the next ones to start today, for the
    /// player's Live games (the playing channel's own game left out).
    func gamesToSwitchTo(from channel: LiveTVChannel?) -> [SportsFixture] {
        let now = clock()
        let playing = channel.flatMap(liveFixture(on:))?.id
        return fixtures.filter { fixture in
            guard fixture.id != playing, bestGroup(for: fixture) != nil else { return false }
            return fixture.isLive || (fixture.state == .scheduled && fixture.kickoff > now
                                      && Calendar.current.isDate(fixture.kickoff, inSameDayAs: now))
        }
    }
}
#endif
