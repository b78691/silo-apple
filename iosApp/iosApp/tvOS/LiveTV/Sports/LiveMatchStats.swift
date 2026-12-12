#if os(tvOS)
import Foundation
import Observation

/// Live match stats in the player (Playback Menu › Live match stats): the
/// score, team stats and latest events of the game on the channel.
///
/// Nothing is asked for until the viewer turns it on, and then only while
/// it is on screen:
///
/// 1. ESPN first, no key needed: the game page's summary
///    (`SportsInsights.loadDetails`, shared with the Match Centre), once a
///    minute.
/// 2. API-Sports only when ESPN doesn't have the game (or has no stats for
///    it), with the viewer's own key; football only. One request finds the
///    game (remembered), then one per update, spaced so the day's remaining
///    requests last the rest of the game (Auto), or as the viewer chose.
///
/// It stops at full time, when switched off, when the channel moves to
/// something that isn't a game, and when the player closes. A refused key,
/// a plan without this season, or a used-up day stop it with a message
/// instead of retrying.

enum LiveMatchStatsLayout: String, CaseIterable, Sendable {
    /// A panel over the right of the picture.
    case panel
    /// One strip along the bottom.
    case ticker
}

/// What the stats show, from whichever source answered.
struct LiveMatchStatsSnapshot: Equatable {
    enum Source: String, Equatable { case espn, apiSports }

    /// `id` is "home" or "away"; `SportsPlay.teamID` uses the same.
    var home: SportsTeam
    var away: SportsTeam
    var homeScore: String?
    var awayScore: String?
    /// "67'", "HT", "FT".
    var status: String?
    var competition: String?
    var stats: [SportsStatLine]
    /// Newest first.
    var plays: [SportsPlay]
    var source: Source
    var fetchedAt: Date
    var isFinished: Bool
}

/// Why there are no stats to show.
enum LiveMatchStatsNotice: Equatable {
    /// ESPN doesn't have this game and there is no API-Sports key.
    case noKey
    /// API-Sports refused the key.
    case badKey
    /// The key's plan doesn't cover the current season (API-Sports' free plan).
    case planExcludesSeason
    /// No requests left today; they come back at `resets`.
    case dailyLimit(resets: Date)
    /// API-Sports' live games don't include this one.
    case notFound
    /// Neither source could be reached.
    case unavailable
}

/// The game on the channel, and the names to look for on API-Sports.
struct LiveMatchTarget: Equatable {
    /// The fixture's id, or one made from the listing's teams and day.
    var key: String
    /// From the Sports hub (ESPN, or TheSportsDB while ESPN is busy).
    var fixture: SportsFixture?
    var homeNames: [String]
    var awayNames: [String]
    /// "Arsenal v Chelsea".
    var title: String
    /// API-Sports is asked only for football (or a listing that could be).
    var allowsAPISports: Bool

    /// ESPN can be asked for this game's summary.
    var espnEligible: Bool {
        guard let fixture else { return false }
        return fixture.race == nil && !fixture.id.contains(":sdb-")
    }

    static func make(fixture: SportsFixture) -> LiveMatchTarget? {
        // A race weekend has no team stats.
        guard fixture.race == nil else { return nil }
        func names(_ team: SportsTeam) -> [String] {
            var out = [team.name, team.shortName]
            out.append(contentsOf: SportsTeamNames.variants(for: team, league: fixture.league))
            return out
        }
        return LiveMatchTarget(key: fixture.id, fixture: fixture, homeNames: names(fixture.home), awayNames: names(fixture.away),
                               title: fixture.title, allowsAPISports: fixture.league.isFootball)
    }

    /// A listing that names two teams ("Premier League: Arsenal v Chelsea").
    /// Films, news and the like are left out by their genre.
    static func make(programme: LiveTVProgramme) -> LiveMatchTarget? {
        guard programme.genre == .sports || programme.genre == .none else { return nil }
        guard let teams = LiveMatchTitle.teams(in: programme.title)
                ?? programme.subtitle.flatMap(LiveMatchTitle.teams(in:)) else { return nil }
        let day = Int(programme.start.timeIntervalSince1970 / 86_400)
        let key = "t:\(SportsText.normalise(teams.home))|\(SportsText.normalise(teams.away))|\(day)"
        return LiveMatchTarget(key: key, fixture: nil, homeNames: [teams.home], awayNames: [teams.away],
                               title: "\(teams.home) v \(teams.away)", allowsAPISports: true)
    }
}

/// Two team names from a listing's title.
enum LiveMatchTitle {
    private static let versus = try! NSRegularExpression(pattern: #"\s+(?:v|vs\.?|versus)\s+"#, options: [.caseInsensitive])
    private static let dash = try! NSRegularExpression(pattern: #"\s+[-–—]\s+"#)
    private static let brackets = try! NSRegularExpression(pattern: #"\s*[\(\[][^\)\]]*[\)\]]"#)

    static func teams(in title: String) -> (home: String, away: String)? {
        var text = title
        text = brackets.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        // "Premier League: Arsenal v Chelsea", "LIVE: …".
        if let colon = text.lastIndex(of: ":") {
            let after = String(text[text.index(after: colon)...])
            if split(after, versus) != nil || split(after, dash) != nil { text = after }
        }
        guard var pair = split(text, versus) ?? split(text, dash) else { return nil }
        // "Football - Arsenal v Chelsea - Premier League": the competition
        // either side goes.
        pair.home = last(pair.home, separatedBy: [" - ", " – ", " | "])
        pair.away = first(pair.away, separatedBy: [" - ", " – ", " | ", ","])
        pair.home = stripLive(pair.home)
        pair.away = stripLive(pair.away)
        let h = SportsText.normalise(pair.home), a = SportsText.normalise(pair.away)
        guard h.count >= 2, a.count >= 2, h != a, pair.home.count <= 40, pair.away.count <= 40 else { return nil }
        return pair
    }

    private static func split(_ text: String, _ pattern: NSRegularExpression) -> (home: String, away: String)? {
        let range = NSRange(text.startIndex..., in: text)
        let matches = pattern.matches(in: text, range: range)
        guard matches.count == 1, let match = matches.first, let r = Range(match.range, in: text) else { return nil }
        let home = text[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
        let away = text[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !home.isEmpty, !away.isEmpty else { return nil }
        return (home, away)
    }

    private static func last(_ text: String, separatedBy separators: [String]) -> String {
        var out = text
        for separator in separators {
            if let r = out.range(of: separator, options: .backwards) { out = String(out[r.upperBound...]) }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func first(_ text: String, separatedBy separators: [String]) -> String {
        var out = text
        for separator in separators {
            if let r = out.range(of: separator) { out = String(out[..<r.lowerBound]) }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func stripLive(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        while let w = words.first, ["live", "live!"].contains(w.lowercased()) { words.removeFirst() }
        while let w = words.last, ["live", "live!"].contains(w.lowercased()) { words.removeLast() }
        return words.joined(separator: " ")
    }
}

/// Whether two names are the same club ("Man Utd" / "Manchester United").
enum LiveMatchNames {
    static func core(_ name: String) -> String {
        SportsText.normalise(name).split(separator: " ")
            .filter { !SportsTeamNames.fillers.contains(String($0)) }
            .joined(separator: " ")
    }

    /// Each club's names (`SportsTeamNames.aliases`), folded once: the live
    /// list can hold hundreds of games, so nothing per comparison is rebuilt.
    private static let aliasGroups: [Set<String>] = SportsTeamNames.aliases.map { entry in
        Set(([entry.key] + entry.value).map { core($0) })
    }

    static func same(_ a: String, _ b: String) -> Bool { sameCore(core(a), core(b)) }

    /// `same` for names already folded with `core`.
    static func sameCore(_ x: String, _ y: String) -> Bool {
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let (short, long) = x.count <= y.count ? (x, y) : (y, x)
        if short.count >= 4, SportsText.contains(long, word: short) { return true }
        return aliasGroups.contains { $0.contains(x) && $0.contains(y) }
    }

    /// The live game that is `target`, if exactly one fits (home and away
    /// either way round: some guides list the away side first).
    static func find(_ target: LiveMatchTarget, in fixtures: [APISportsFixture]) -> APISportsFixture? {
        let homes = Set(target.homeNames.map(core)).filter { !$0.isEmpty }
        let aways = Set(target.awayNames.map(core)).filter { !$0.isEmpty }
        func fits(_ names: Set<String>, _ candidate: String) -> Bool { names.contains { sameCore($0, candidate) } }
        var hit: APISportsFixture?
        for fixture in fixtures {
            let home = core(fixture.home), away = core(fixture.away)
            guard (fits(homes, home) && fits(aways, away)) || (fits(homes, away) && fits(aways, home)) else { continue }
            // Two games fit: neither is trusted.
            if hit != nil { return nil }
            hit = fixture
        }
        return hit
    }

    /// "ARS" for a crest without a logo.
    static func abbreviation(_ name: String) -> String {
        let words = core(name).split(separator: " ")
        guard let first = words.first else { return String(name.prefix(3)).uppercased() }
        return String((words.count >= 3 ? words.map { $0.prefix(1) }.joined() : String(first)).prefix(3)).uppercased()
    }
}

/// How long to wait before the next update.
enum LiveMatchStatsPlanner {
    /// ESPN: the same pace as the Match Centre.
    static let espnInterval: TimeInterval = 60
    /// Requests kept back from Auto, so the day isn't spent to the last one.
    static let reserve = 3
    /// Auto without a count to go by yet.
    static let fallback: TimeInterval = 120
    static let minimum: TimeInterval = 30
    static let maximum: TimeInterval = 600
    /// During half-time and other breaks.
    static let breakInterval: TimeInterval = 300

    /// Minutes until the game is likely over, from its status.
    static func minutesLeft(_ fixture: APISportsFixture) -> Double {
        let elapsed = Double(fixture.elapsed ?? 0)
        switch fixture.status {
        case "1H": return max(45 - elapsed, 0) + 15 + 50
        case "HT": return 50
        case "2H": return max(95 - elapsed, 5)
        case "ET": return max(125 - elapsed, 5)
        case "BT": return 20
        case "P": return 10
        default: return 30
        }
    }

    /// Seconds to the next API-Sports update; nil when today's requests
    /// are (all but) used up. `setting` 0 is Auto.
    static func apiInterval(setting: Int, remaining: Int?, fixture: APISportsFixture) -> TimeInterval? {
        if let remaining, remaining <= reserve { return nil }
        var seconds: TimeInterval
        if setting > 0 {
            seconds = TimeInterval(setting)
        } else if let remaining {
            seconds = minutesLeft(fixture) * 60 / Double(remaining - reserve)
            seconds = min(max(seconds, minimum), maximum)
        } else {
            seconds = fallback
        }
        if fixture.isBreak { seconds = max(seconds, breakInterval) }
        return seconds
    }
}

/// What API-Sports has said, kept while the app runs so closing and
/// reopening the player doesn't ask again: which live game each listing
/// is, the listings it doesn't have, and a refusal that holds until the key
/// changes (or the day turns, for the daily limit).
@MainActor
final class LiveMatchStatsMemory {
    static let shared = LiveMatchStatsMemory()

    var fixtureIDs: [String: Int] = [:]
    var notFound: Set<String> = []
    private var refusal: (key: String, notice: LiveMatchStatsNotice)?

    func notice(for key: String, now: Date) -> LiveMatchStatsNotice? {
        guard let refusal, refusal.key == key else { return nil }
        if case .dailyLimit(let resets) = refusal.notice, now >= resets {
            self.refusal = nil
            return nil
        }
        return refusal.notice
    }

    func refuse(_ notice: LiveMatchStatsNotice, key: String) {
        refusal = (key, notice)
    }

    /// A new key starts afresh.
    func keyChanged() {
        refusal = nil
        notFound = []
    }
}

@MainActor
@Observable
final class LiveMatchStatsController {
    /// The viewer turned it on (this player session only: it is off again
    /// the next time the player opens).
    private(set) var isOn = false
    private(set) var target: LiveMatchTarget?
    private(set) var snapshot: LiveMatchStatsSnapshot?
    private(set) var notice: LiveMatchStatsNotice?
    private(set) var isLoading = false
    private(set) var nextUpdate: Date?
    /// Today's API-Sports requests, when known.
    private(set) var quota: APISportsQuota?
    var layout: LiveMatchStatsLayout {
        didSet { settings.matchStatsLayout = layout }
    }

    @ObservationIgnored private let settings: LiveTVSettings
    @ObservationIgnored private let apiKey: () -> String?
    @ObservationIgnored private let transport: LiveTVTransport
    @ObservationIgnored private let clock: () -> Date
    private var center: SportsCenter { SportsCenter.shared }
    private var insights: SportsInsights { SportsInsights.shared }
    private var memory: LiveMatchStatsMemory { LiveMatchStatsMemory.shared }
    /// How long after kick-off an empty ESPN summary is waited on before
    /// API-Sports is tried.
    static let espnGrace: TimeInterval = 10 * 60

    @ObservationIgnored private var loop: Task<Void, Never>?
    /// On screen (not under the guide, the app in front).
    @ObservationIgnored private var visible = true
    /// The game is over or a refusal stopped it: nothing more to ask.
    @ObservationIgnored private var done = false

    init(settings: LiveTVSettings = .shared,
         apiKey: @escaping () -> String? = { LiveTVKeychain.shared.apiSportsKey },
         transport: LiveTVTransport = LiveTVURLSessionTransport.shared,
         clock: @escaping () -> Date = { Date() }) {
        self.settings = settings
        self.apiKey = apiKey
        self.transport = transport
        self.clock = clock
        self.layout = settings.matchStatsLayout
        self.quota = settings.apiSportsQuota
    }

    /// Whether there is a key, read from the Keychain once per player (and
    /// again when the stats are turned on), not on every menu redraw.
    @ObservationIgnored private var keyKnown: Bool?
    var hasKey: Bool {
        if let keyKnown { return keyKnown }
        let known = apiKey() != nil
        keyKnown = known
        return known
    }

    /// The game on `channel`, if it is showing one stats can be had for.
    /// Makes no request.
    func target(channel: LiveTVChannel, programme: LiveTVProgramme?) -> LiveMatchTarget? {
        if let fixture = center.liveFixture(on: channel) { return LiveMatchTarget.make(fixture: fixture) }
        // A listing that names two teams, outside the Sports hub's leagues:
        // only API-Sports can help, so only with a key.
        guard hasKey, let programme, programme.isAiring(at: clock()) else { return nil }
        return LiveMatchTarget.make(programme: programme)
    }

    func toggle(channel: LiveTVChannel, programme: LiveTVProgramme?) {
        if isOn { turnOff() } else { turnOn(channel: channel, programme: programme) }
    }

    func turnOn(channel: LiveTVChannel, programme: LiveTVProgramme?) {
        keyKnown = apiKey() != nil
        if !isOn { LiveTVActivity.shared.enter(.matchStats) }
        isOn = true
        reset(to: target(channel: channel, programme: programme))
        restart()
    }

    func turnOff() {
        if isOn { LiveTVActivity.shared.leave(.matchStats) }
        isOn = false
        loop?.cancel()
        loop = nil
        nextUpdate = nil
        isLoading = false
    }

    /// The channel or its programme changed: another game starts afresh,
    /// the same one carries on.
    func contextChanged(channel: LiveTVChannel, programme: LiveTVProgramme?) {
        guard isOn else { return }
        let next = target(channel: channel, programme: programme)
        if next?.key == target?.key {
            target = next
            return
        }
        reset(to: next)
        restart()
    }

    /// Paused while hidden (under the guide, the app in the background);
    /// picks up when it is due.
    func setVisible(_ isVisible: Bool) {
        guard isVisible != visible else { return }
        visible = isVisible
        if isVisible { restart(due: nextUpdate) } else { loop?.cancel(); loop = nil }
    }

    /// The player closed.
    func stop() { turnOff() }

    private func reset(to newTarget: LiveMatchTarget?) {
        loop?.cancel()
        loop = nil
        target = newTarget
        snapshot = nil
        notice = nil
        nextUpdate = nil
        done = false
    }

    private func restart(due: Date? = nil) {
        loop?.cancel()
        loop = nil
        guard isOn, visible, !done, target != nil else { return }
        let wait = max(due.map { $0.timeIntervalSince(clock()) } ?? 0, 0)
        loop = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            while !Task.isCancelled {
                guard let self else { return }
                self.isLoading = self.snapshot == nil && self.notice == nil
                let next = await self.step()
                guard !Task.isCancelled else { return }
                self.isLoading = false
                guard let next else {
                    self.done = true
                    self.nextUpdate = nil
                    return
                }
                self.nextUpdate = self.clock().addingTimeInterval(next)
                try? await Task.sleep(nanoseconds: UInt64(next * 1_000_000_000))
            }
        }
    }

    // MARK: One update

    /// Asks the right source once. Returns the seconds to the next update,
    /// or nil when there is nothing more to ask.
    private func step() async -> TimeInterval? {
        guard let target else { return nil }
        if let fixture = target.fixture, target.espnEligible {
            let current = center.fixture(id: fixture.id) ?? fixture
            await insights.loadDetails(for: current)
            if Task.isCancelled { return nil }
            if let details = insights.matchDetails(current.id) {
                let hasStats = !details.stats.isEmpty || !details.plays.isEmpty
                // Just after kick-off ESPN often has nothing yet: that isn't
                // a reason to spend API-Sports requests.
                if hasStats || clock() < current.kickoff.addingTimeInterval(Self.espnGrace) {
                    snapshot = Self.snapshot(espn: current, details: details, at: clock())
                    notice = nil
                    return current.state == .finished ? nil : LiveMatchStatsPlanner.espnInterval
                }
            }
            // ESPN couldn't be reached: what it showed stays, and it is
            // asked again in a while rather than spending API-Sports.
            if insights.hasFailed(SportsInsights.detailsKey(current.id)), snapshot?.source == .espn {
                return 2 * LiveMatchStatsPlanner.espnInterval
            }
        }
        return await apiSportsStep(target)
    }

    private func apiSportsStep(_ target: LiveMatchTarget) async -> TimeInterval? {
        guard target.allowsAPISports, let key = apiKey() else {
            // ESPN only failed for now: it is asked again in a while.
            if target.espnEligible, insights.hasFailed(SportsInsights.detailsKey(target.key)) {
                show(.unavailable)
                return 2 * LiveMatchStatsPlanner.espnInterval
            }
            show(.noKey)
            return nil
        }
        let now = clock()
        if let refused = memory.notice(for: key, now: now) {
            show(refused)
            return nil
        }
        if memory.notFound.contains(target.key) {
            show(.notFound)
            return nil
        }
        let client = APISportsClient(key: key, transport: transport)
        do {
            var id = memory.fixtureIDs[target.key]
            if id == nil {
                let (live, quota) = try await client.liveFixtures()
                record(quota)
                // Switched off or moved to another channel meanwhile: what
                // came back belongs to the old game, so nothing is shown.
                if Task.isCancelled { return nil }
                guard let found = LiveMatchNames.find(target, in: live) else {
                    memory.notFound.insert(target.key)
                    show(.notFound)
                    return nil
                }
                memory.fixtureIDs[target.key] = found.id
                id = found.id
            }
            guard let id else { return nil }
            let (match, quota) = try await client.match(id: id)
            record(quota)
            if Task.isCancelled { return nil }
            guard let match else {
                show(.notFound)
                return nil
            }
            snapshot = Self.snapshot(api: match, target: target, at: clock())
            notice = nil
            if match.fixture.isFinished { return nil }
            let remaining = self.quota.flatMap { $0.isCurrent(now: clock()) ? $0.remaining : nil }
            guard let next = LiveMatchStatsPlanner.apiInterval(setting: settings.apiSportsIntervalSeconds,
                                                                remaining: remaining, fixture: match.fixture) else {
                let resets = APISportsQuota.nextReset(after: clock())
                memory.refuse(.dailyLimit(resets: resets), key: key)
                show(.dailyLimit(resets: resets))
                return nil
            }
            return next
        } catch let error as APISportsError {
            if Task.isCancelled { return nil }
            switch error {
            case .badKey:
                memory.refuse(.badKey, key: key)
                show(.badKey)
                return nil
            case .planExcludesSeason:
                memory.refuse(.planExcludesSeason, key: key)
                show(.planExcludesSeason)
                return nil
            case .dailyLimit:
                let resets = APISportsQuota.nextReset(after: clock())
                memory.refuse(.dailyLimit(resets: resets), key: key)
                show(.dailyLimit(resets: resets))
                return nil
            case .rateLimited:
                return 90
            case .refused, .unreachable:
                if snapshot == nil { show(.unavailable) }
                return 180
            }
        } catch {
            // Cancelled (switched off, another channel): nothing to show.
            if Task.isCancelled { return nil }
            // Paused by the gate, no connection: what is shown stays.
            if snapshot == nil { show(.unavailable) }
            return 180
        }
    }

    /// A message in place of the stats (the last ones stay if there were any
    /// and it is only a pause).
    private func show(_ notice: LiveMatchStatsNotice) {
        self.notice = notice
        switch notice {
        case .dailyLimit, .unavailable: break
        default: snapshot = nil
        }
    }

    private func record(_ update: APISportsQuota?) {
        guard let update else { return }
        let merged = update.merged(over: quota)
        quota = merged
        settings.apiSportsQuota = merged
    }

    // MARK: Snapshots

    static func snapshot(espn fixture: SportsFixture, details: SportsMatchDetails, at now: Date) -> LiveMatchStatsSnapshot {
        var home = fixture.home, away = fixture.away
        let homeID = home.id, awayID = away.id
        home.id = "home"
        away.id = "away"
        let plays = details.plays.map { play -> SportsPlay in
            var play = play
            play.teamID = play.teamID == homeID ? "home" : (play.teamID == awayID ? "away" : nil)
            return play
        }
        return LiveMatchStatsSnapshot(home: home, away: away, homeScore: fixture.homeScore, awayScore: fixture.awayScore,
                                      status: fixture.statusText, competition: fixture.competition ?? fixture.league.name,
                                      stats: details.stats, plays: plays, source: .espn, fetchedAt: now,
                                      isFinished: fixture.state == .finished)
    }

    static func snapshot(api match: APISportsMatch, target: LiveMatchTarget, at now: Date) -> LiveMatchStatsSnapshot {
        let f = match.fixture
        func team(_ side: String, name: String, logo: String?) -> SportsTeam {
            var team = SportsTeam(id: side, name: name, shortName: name,
                                  abbreviation: LiveMatchNames.abbreviation(name), logoURL: logo)
            // The hub's colours and short name, when it knows the club.
            if let known = [target.fixture?.home, target.fixture?.away].compactMap({ $0 }).first(where: {
                LiveMatchNames.same($0.name, name) || LiveMatchNames.same($0.shortName, name)
            }) {
                team.shortName = known.shortName
                team.abbreviation = known.abbreviation
                team.colorHex = known.colorHex
                team.alternateColorHex = known.alternateColorHex
            }
            return team
        }
        return LiveMatchStatsSnapshot(home: team("home", name: f.home, logo: f.homeLogo),
                                      away: team("away", name: f.away, logo: f.awayLogo),
                                      homeScore: f.homeGoals.map(String.init) ?? "0",
                                      awayScore: f.awayGoals.map(String.init) ?? "0",
                                      status: f.statusText, competition: f.competition,
                                      stats: match.stats, plays: match.plays, source: .apiSports, fetchedAt: now,
                                      isFinished: f.isFinished)
    }
}
#endif
