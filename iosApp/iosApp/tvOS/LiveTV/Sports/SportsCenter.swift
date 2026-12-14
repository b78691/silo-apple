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

    /// Days ahead the hub lists (the feed is kept from two days back, US
    /// Eastern, so the viewer's whole yesterday is there even ahead of New
    /// York, to six days ahead: `days(around:)`).
    static let futureDays = 6

    private(set) var fixtures: [SportsFixture] = []
    /// Each fixture's channels, by fixture id (every account's).
    private(set) var groups: [String: [SportsChannelGroup]] = [:]
    private(set) var isLoading = false
    /// Nothing could be loaded and nothing was cached.
    private(set) var failed = false
    /// ESPN pushed back (rate limit, outage) and is being left alone for a
    /// few minutes; the hub says so and points to Settings › Sports.
    private(set) var espnPaused = false
    /// The viewer's country (nil until picked).
    var country: SportsCountry? {
        didSet { settings.sportsCountry = country }
    }
    var hideScores: Bool {
        didSet { settings.sportsHideScores = hideScores }
    }
    /// The teams the viewer follows (My Teams).
    var favourites: [SportsFavourite] {
        didSet { settings.sportsFavourites = favourites }
    }
    /// The leagues the viewer hid (Settings › Sports, or Leagues in the
    /// hub): their games aren't shown anywhere and their days aren't asked for.
    var hiddenLeagues: Set<SportsLeague> {
        didSet {
            guard hiddenLeagues != oldValue else { return }
            settings.sportsHiddenLeagues = hiddenLeagues
            applyLeagueFilter()
            // A league shown again needs its days (the cache first, so at
            // once), if Sports has loaded at all: Settings alone asks nothing.
            if hasLoaded, !isDemo, !oldValue.subtracting(hiddenLeagues).isEmpty { Task { await load() } }
        }
    }
    @ObservationIgnored private var hasLoaded = false
    /// The leagues not hidden, in the hub's order.
    var shownLeagues: [SportsLeague] { SportsLeague.allCases.filter { !hiddenLeagues.contains($0) } }
    /// Every loaded fixture, hidden leagues' too: `fixtures` is this
    /// without them.
    @ObservationIgnored private var allFixtures: [SportsFixture] = []
    /// Every team in the fixtures, by ESPN id: standings and schedules send
    /// teams without their colours, and get them back from here.
    private(set) var teamsByID: [String: SportsTeam] = [:]
    @ObservationIgnored private var teamsByName: [String: SportsTeam] = [:]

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
        favourites = settings.sportsFavourites
        hiddenLeagues = settings.sportsHiddenLeagues
    }

    /// Picks up changes made in Live TV Settings.
    func reloadPreferences() {
        if country != settings.sportsCountry { country = settings.sportsCountry }
        if hideScores != settings.sportsHideScores { hideScores = settings.sportsHideScores }
        if hiddenLeagues != settings.sportsHiddenLeagues { hiddenLeagues = settings.sportsHiddenLeagues }
    }

    /// Reads every sports choice again after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        reloadPreferences()
        favourites = settings.sportsFavourites
    }

    /// Whether the viewer entered their own TheSportsDB key.
    var hasOwnSportsDBKey: Bool { settings.sportsDBKey != nil }

    /// TheSportsDB with the viewer's key, if they entered one.
    private var sportsDB: SportsDBClient { SportsDBClient(key: settings.sportsDBKey) }

    /// "Try again" after a failure: lifts ESPN's pause and loads afresh.
    func retry() async {
        await SportsRequestGate.espn.resume()
        await load(force: true)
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
        hasLoaded = true
        defer { isLoading = false }
        let now = clock()
        let days = Self.days(around: now)
        await cache.prune(keeping: Set(days))
        let leagues = shownLeagues

        // 1. What is cached, shown straight away.
        var byKey: [String: (fixtures: [SportsFixture], fetchedAt: Date)] = [:]
        for league in leagues {
            for day in days {
                if let hit = await cache.cached(league: league, day: day) { byKey["\(league.rawValue)|\(day)"] = hit }
            }
        }
        publish(Self.freshestFirst(byKey.values))

        // 2. Stale days from ESPN, four at a time through its request
        // budget, today first, then the days either side, each batch shown
        // as it lands.
        let today = SportsScoreboardClient.dayString(now)
        let stale = leagues.flatMap { league in
            days.compactMap { day -> (SportsLeague, String)? in
                let hit = byKey["\(league.rawValue)|\(day)"]
                return force || Self.isStale(hit, day: day, now: now) ? (league, day) : nil
            }
        }.sorted { Self.priority(day: $0.1, today: today) < Self.priority(day: $1.1, today: today) }
        var failures = 0
        var missing: [(SportsLeague, String)] = []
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
                guard let fetched else {
                    failures += 1
                    if byKey["\(league.rawValue)|\(day)"] == nil { missing.append((league, day)) }
                    continue
                }
                await cache.store(fetched, league: league, day: day, at: now)
                byKey["\(league.rawValue)|\(day)"] = (fetched, now)
            }
            publish(Self.freshestFirst(byKey.values))
        }
        if failures > 0 { Self.logger.info("Sports: \(failures) scoreboard request(s) failed") }

        // 3. Days ESPN couldn't give and nothing cached: yesterday to
        // tomorrow from TheSportsDB, kept in memory only so ESPN is asked
        // again next time.
        let nearby = Set(days.filter { abs(Self.priority(day: $0, today: today)) <= 2 })
        let fallback = missing.filter { nearby.contains($0.1) && SportsDBClient.leagueID($0.0) != nil }
        if !fallback.isEmpty {
            let source = sportsDB
            for (league, day) in fallback {
                guard let found = try? await source.fixtures(league: league, day: day) else { continue }
                byKey["\(league.rawValue)|\(day)|sportsdb"] = (found, .distantPast)
            }
            publish(Self.freshestFirst(byKey.values))
        }
        failed = fixtures.isEmpty && failures > 0
        espnPaused = await SportsRequestGate.espn.isPaused

        // 4. Channels from the guide.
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
        allFixtures = list.filter { seen.insert($0.id).inserted }.sorted {
            $0.kickoff != $1.kickoff ? $0.kickoff < $1.kickoff : $0.id < $1.id
        }
        applyLeagueFilter()
    }

    /// `fixtures` from `allFixtures` without the hidden leagues.
    private func applyLeagueFilter() {
        let hidden = hiddenLeagues
        fixtures = hidden.isEmpty ? allFixtures : allFixtures.filter { !hidden.contains($0.league) }
        var byID: [String: SportsTeam] = [:]
        var byName: [String: SportsTeam] = [:]
        for fixture in fixtures where fixture.hasTeams {
            for team in [fixture.home, fixture.away] where !team.id.hasPrefix("sdb:") {
                byID[team.id] = team
                byName[SportsText.normalise(team.name)] = team
            }
        }
        if byID != teamsByID { teamsByID = byID }
        teamsByName = byName
    }

    /// The feed days to keep: two days back to six ahead, US Eastern. Two
    /// back, not one: for a viewer ahead of New York (UK, Europe) their
    /// yesterday starts in New York's day before.
    nonisolated static func days(around now: Date) -> [String] {
        (-2...6).map { SportsScoreboardClient.dayString(now.addingTimeInterval(Double($0) * 86_400)) }
    }

    /// The order days are fetched in (feed days, `yyyyMMdd`): 0 today, 1
    /// yesterday, 2 tomorrow, 3 the day before, 4 the day after, and so on.
    nonisolated static func priority(day: String, today: String) -> Int {
        let parse = { (text: String) -> Date? in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            guard text.count == 8, let y = Int(text.prefix(4)), let m = Int(text.dropFirst(4).prefix(2)),
                  let d = Int(text.suffix(2)) else { return nil }
            return calendar.date(from: DateComponents(year: y, month: m, day: d))
        }
        guard let a = parse(day), let b = parse(today) else { return 0 }
        let offset = Int((a.timeIntervalSince(b) / 86_400).rounded())
        // Today, then yesterday and tomorrow, then outward.
        return offset >= 0 ? offset * 2 : -offset * 2 - 1
    }

    /// Whether a cached day should be asked for again: today often (more
    /// often with a game on), the days ahead a few times a day (once a day
    /// when the league had nothing on it), a finished past day never.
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
            if hit.fixtures.isEmpty { return age > 3600 }
            return age > (active ? 60 : 15 * 60)
        }
        return age > (hit.fixtures.isEmpty ? 24 * 3600 : 6 * 3600)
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
        var refused: Set<SportsLeague> = []
        for pair in pairs {
            let parts = pair.split(separator: "|").map(String.init)
            guard parts.count == 2, let league = SportsLeague(rawValue: parts[0]) else { continue }
            guard let fresh = try? await client.fixtures(league: league, day: parts[1]) else {
                refused.insert(league)
                continue
            }
            await cache.store(fresh, league: league, day: parts[1], at: now)
            let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            updated = updated.map { byID[$0.id] ?? $0 }
        }
        // ESPN paused: live scores from TheSportsDB, only with the viewer's
        // own key (the free one has none).
        let source = sportsDB
        if source.isPremium, !refused.isEmpty, await SportsRequestGate.espn.isPaused {
            for league in refused where SportsDBClient.leagueID(league) != nil {
                guard let live = try? await source.liveScores(league) else { continue }
                updated = SportsDBClient.apply(live, to: updated)
            }
        }
        publish(updated)
        espnPaused = await SportsRequestGate.espn.isPaused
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
            for b in list { index["\(b.channel.accountID)#\(b.channel.streamID)", default: []].append(id) }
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

    /// The hub's copy of an ESPN event, whichever league it was filed under
    /// (a team page lists a club's cup games under its league).
    func fixture(eventID: String) -> SportsFixture? {
        fixtures.first { $0.id.hasSuffix(":\(eventID)") }
    }

    /// `team` with the colours and crest the scoreboard has for it.
    func enriched(_ team: SportsTeam) -> SportsTeam {
        let known = teamsByID[team.id] ?? teamsByName[SportsText.normalise(team.name)]
        guard let known else { return team }
        var out = team
        if team.id.hasPrefix("sdb:") { out.id = known.id }
        out.colorHex = team.colorHex ?? known.colorHex
        out.alternateColorHex = team.alternateColorHex ?? known.alternateColorHex
        out.logoURL = team.logoURL ?? known.logoURL
        out.location = team.location ?? known.location
        return out
    }

    // MARK: My Teams

    func isFollowing(_ team: SportsTeam, in league: SportsLeague) -> Bool {
        favourites.contains { $0.team.id == team.id && ($0.league == league || ($0.league.isFootball && league.isFootball)) }
    }

    func toggleFollow(_ team: SportsTeam, in league: SportsLeague) {
        if isFollowing(team, in: league) {
            favourites.removeAll { $0.team.id == team.id && ($0.league == league || ($0.league.isFootball && league.isFootball)) }
        } else {
            favourites.append(SportsFavourite(league: league, team: enriched(team)))
        }
    }

    /// A followed team plays in it.
    func isStarred(_ fixture: SportsFixture) -> Bool {
        favourites.contains { $0.plays(in: fixture) }
    }

    /// The team's game now, or its next one this week.
    func nextGame(for favourite: SportsFavourite) -> SportsFixture? {
        let games = fixtures.filter { favourite.plays(in: $0) }
        return games.first(where: \.isLive) ?? games.first { $0.state == .scheduled && $0.kickoff > clock().addingTimeInterval(-3 * 3600) }
    }

    /// Finished games in a league (or a followed team's), for knowing when a
    /// table or schedule has changed.
    func finishedIDs(where include: (SportsFixture) -> Bool) -> Set<String> {
        Set(fixtures.filter { $0.state == .finished && include($0) }.map(\.id))
    }

    var now: Date { clock() }

    func channelGroups(for fixture: SportsFixture) -> [SportsChannelGroup] { groups[fixture.id] ?? [] }

    /// Channel groups by country, the viewer's first.
    func countries(for fixture: SportsFixture) -> [(SportsCountry?, [SportsChannelGroup])] {
        SportsChannelGroup.ordered(channelGroups(for: fixture), first: country)
    }

    /// The channel to play for a fixture: the one chosen for its league
    /// ("Always watch … on") when its guide shows the game, else the best
    /// in the viewer's country, else the best anywhere.
    func bestGroup(for fixture: SportsFixture) -> SportsChannelGroup? {
        _ = ruleRevision
        if let chosen = leagueChannel(fixture.league),
           let group = channelGroups(for: fixture).first(where: { $0.id == chosen }) {
            return group
        }
        return countries(for: fixture).first?.1.first
    }

    /// Every channel showing the fixture, best first (the league's chosen
    /// channel leading): Up/Down in the player moves between them.
    func lineup(for fixture: SportsFixture) -> [LiveTVChannel] {
        var list = countries(for: fixture).flatMap { $0.1.map(\.primary.channel) }
        if let best = bestGroup(for: fixture)?.primary.channel,
           let index = list.firstIndex(where: { $0.accountID == best.accountID && $0.streamID == best.streamID }) {
            list.insert(list.remove(at: index), at: 0)
        }
        return list
    }

    // MARK: A league's channel

    /// The channel group chosen for a league (nil: ask each time).
    func leagueChannel(_ league: SportsLeague) -> String? {
        settings.sportsLeagueChannels[league.rawValue]
    }

    func setLeagueChannel(_ groupID: String?, for league: SportsLeague) {
        var rules = settings.sportsLeagueChannels
        rules[league.rawValue] = groupID
        settings.sportsLeagueChannels = rules
        ruleRevision += 1
    }

    /// Bumped when a league's channel changes, so Watch buttons redraw.
    private(set) var ruleRevision = 0

    /// Channels that show this league's games in the guide (from every game
    /// of it in the fixtures), the viewer's country first.
    func channelCandidates(for league: SportsLeague) -> [SportsChannelGroup] {
        var seen = Set<String>()
        var all: [SportsChannelGroup] = []
        for fixture in fixtures where fixture.league == league {
            for group in channelGroups(for: fixture) where seen.insert(group.id).inserted { all.append(group) }
        }
        return SportsChannelGroup.ordered(all, first: country).flatMap(\.1)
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
