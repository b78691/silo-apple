#if os(tvOS)
import Foundation

/// TheSportsDB (thesportsdb.com), the fallback while ESPN is paused or
/// failing: fixtures for a day, the top of a football table, and, with the
/// viewer's own paid key, live scores. Never asked while ESPN answers.
///
/// The free key (`123`) is 30 requests a minute on paper, but Cloudflare
/// refuses bursts sooner, and it caps what comes back (three events a day,
/// five table rows). A key entered in Live TV Settings › Sports lifts both
/// and unlocks the v2 live scores.
struct SportsDBClient: Sendable {
    static let freeKey = "123"

    var transport: LiveTVTransport = LiveTVURLSessionTransport.shared
    /// The viewer's key; nil uses the free one.
    var key: String?
    var baseURL = URL(string: "https://www.thesportsdb.com/api")!

    var isPremium: Bool { key != nil }
    var gate: SportsRequestGate { isPremium ? .sportsDBPremium : .sportsDBFree }

    /// TheSportsDB's league ids (college sports aren't there; the UFC is left
    /// to ESPN, and so are the WNBA, the Europa League and the Scottish
    /// Premiership until their ids are checked against the feed).
    static func leagueID(_ league: SportsLeague) -> String? {
        switch league {
        case .premierLeague: return "4328"
        case .championship: return "4329"
        case .laLiga: return "4335"
        case .serieA: return "4332"
        case .bundesliga: return "4331"
        case .ligue1: return "4334"
        case .eredivisie: return "4337"
        case .primeiraLiga: return "4344"
        case .mls: return "4346"
        case .championsLeague: return "4480"
        case .europaLeague, .scottishPremiership: return nil
        case .formula1: return "4370"
        case .ufc: return nil // cards, not two teams: ESPN only
        case .nba: return "4387"
        case .wnba: return nil
        case .nfl: return "4391"
        case .nhl: return "4380"
        case .mlb: return "4424"
        case .collegeBasketball, .collegeFootball: return nil
        }
    }

    private func v1(_ endpoint: String, _ query: [String: String]) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/json")
            .appendingPathComponent(key ?? Self.freeKey).appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)!
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.url!
    }

    func dayURL(league: SportsLeague, day: String) -> URL? {
        guard let id = Self.leagueID(league) else { return nil }
        return v1("eventsday.php", ["d": Self.isoDay(day), "l": id])
    }

    func tableURL(_ league: SportsLeague) -> URL? {
        guard league.isFootball, let id = Self.leagueID(league) else { return nil }
        return v1("lookuptable.php", ["l": id])
    }

    func liveURL(_ league: SportsLeague) -> URL? {
        guard isPremium, let id = Self.leagueID(league) else { return nil }
        return baseURL.appendingPathComponent("v2/json/livescore").appendingPathComponent(id)
    }

    /// A key as Settings shows it: "••••1234".
    static func masked(_ key: String) -> String {
        key.count <= 4 ? String(repeating: "•", count: key.count) : "••••" + key.suffix(4)
    }

    enum KeyCheck: Equatable, Sendable { case valid, invalid, unknown }

    /// Whether TheSportsDB accepts `key`: one small request (the Premier
    /// League's record). A refused key comes back as HTTP 400 ("Invalid
    /// Premium API key"); no answer at all is `.unknown`.
    static func check(key: String, transport: LiveTVTransport = LiveTVURLSessionTransport.shared) async -> KeyCheck {
        let client = SportsDBClient(transport: transport, key: key)
        let url = client.v1("lookupleague.php", ["id": "4328"])
        do {
            let data = try await SportsHTTP.get(url, gate: .sportsDBPremium, transport: transport)
            struct Root: Decodable { var leagues: SportsLossyArray<SportsFlexString>? }
            let root = try? JSONDecoder().decode(Root.self, from: data)
            return (root?.leagues?.elements.isEmpty == false) ? .valid : .invalid
        } catch SportsSourceError.badStatus(let code) where (400..<500).contains(code) && code != 429 {
            return .invalid
        } catch {
            return .unknown
        }
    }

    /// `20261213` → `2026-12-13`.
    static func isoDay(_ day: String) -> String {
        guard day.count == 8 else { return day }
        let chars = Array(day)
        return "\(String(chars[0..<4]))-\(String(chars[4..<6]))-\(String(chars[6..<8]))"
    }

    func fixtures(league: SportsLeague, day: String) async throws -> [SportsFixture] {
        guard let url = dayURL(league: league, day: day) else { return [] }
        return try Self.parseEvents(try await SportsHTTP.get(url, gate: gate, transport: transport), league: league)
    }

    func table(_ league: SportsLeague) async throws -> SportsTable? {
        guard let url = tableURL(league) else { return nil }
        return try Self.parseTable(try await SportsHTTP.get(url, gate: gate, transport: transport), league: league,
                                   partial: !isPremium)
    }

    func liveScores(_ league: SportsLeague) async throws -> [SportsDBLive] {
        guard let url = liveURL(league), let key else { return [] }
        let data = try await SportsHTTP.get(url, gate: gate, transport: transport, headers: ["X-API-KEY": key])
        return try Self.parseLive(data)
    }

    // MARK: Parsing

    private struct EventsRoot: Decodable { var events: SportsLossyArray<Event>? }

    private struct Event: Decodable {
        var idEvent: SportsFlexString?
        var strTimestamp: String?
        var dateEvent: String?
        var strTime: String?
        var strHomeTeam: String?
        var strAwayTeam: String?
        var idHomeTeam: SportsFlexString?
        var idAwayTeam: SportsFlexString?
        var intHomeScore: SportsFlexString?
        var intAwayScore: SportsFlexString?
        var strStatus: String?
        var strProgress: String?
        var strPostponed: String?
        var strVenue: String?
        var strHomeTeamBadge: String?
        var strAwayTeamBadge: String?
    }

    /// TheSportsDB's timestamps are UTC without a zone.
    static func parseTimestamp(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = SportsScoreboardClient.parseDate(text) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// "NS", "FT", "Match Finished", "2H", "HT", "Postponed".
    static func state(status: String?, postponed: String?, hasScore: Bool) -> SportsFixture.State {
        if postponed?.lowercased() == "yes" { return .postponed }
        let s = (status ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        if ["postponed", "pst", "canc", "cancelled", "canceled", "abd", "abandoned"].contains(s) { return .postponed }
        if ["ft", "aet", "pen", "match finished", "finished", "aot", "ap", "after over time"].contains(s) || s.hasPrefix("match finished") {
            return .finished
        }
        if s.isEmpty || ["ns", "not started", "tbd", "time to be defined"].contains(s) { return .scheduled }
        return hasScore ? .live : .scheduled
    }

    private static func team(id: String?, name: String, badge: String?) -> SportsTeam {
        SportsTeam(id: "sdb:\(id ?? name)", name: name, shortName: name,
                   abbreviation: String(name.filter { !$0.isWhitespace }.prefix(3)).uppercased(),
                   logoURL: badge.map { url in ["/tiny", "/small", "/medium"].contains { url.hasSuffix($0) } ? url : url + "/small" })
    }

    static func parseEvents(_ data: Data, league: SportsLeague) throws -> [SportsFixture] {
        let root = try JSONDecoder().decode(EventsRoot.self, from: data)
        return (root.events?.elements ?? []).compactMap { event in
            guard let id = event.idEvent?.value, let homeName = event.strHomeTeam, let awayName = event.strAwayTeam,
                  let kickoff = parseTimestamp(event.strTimestamp)
                    ?? parseTimestamp(event.dateEvent.map { "\($0)T\(event.strTime ?? "00:00:00")" }) else { return nil }
            let hasScore = event.intHomeScore?.value != nil && event.intAwayScore?.value != nil
            let state = Self.state(status: event.strStatus, postponed: event.strPostponed, hasScore: hasScore)
            let showsScore = state == .live || state == .finished
            return SportsFixture(id: "\(league.rawValue):sdb-\(id)", league: league, kickoff: kickoff,
                                 home: team(id: event.idHomeTeam?.value, name: homeName, badge: event.strHomeTeamBadge),
                                 away: team(id: event.idAwayTeam?.value, name: awayName, badge: event.strAwayTeamBadge),
                                 state: state,
                                 statusText: state == .live ? liveClock(event.strProgress, status: event.strStatus)
                                     : (state == .finished ? "FT" : nil),
                                 homeScore: showsScore ? event.intHomeScore?.value : nil,
                                 awayScore: showsScore ? event.intAwayScore?.value : nil,
                                 venue: event.strVenue.flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// "67" → "67'"; otherwise the status ("HT", "Q3").
    static func liveClock(_ progress: String?, status: String?) -> String? {
        if let progress, !progress.isEmpty {
            return progress.allSatisfy(\.isNumber) ? "\(progress)'" : progress
        }
        return status
    }

    private struct TableRoot: Decodable { var table: SportsLossyArray<Row>? }

    private struct Row: Decodable {
        var intRank: SportsFlexString?
        var idTeam: SportsFlexString?
        var strTeam: String?
        var strBadge: String?
        var strDescription: String?
        var intPlayed: SportsFlexString?
        var intWin: SportsFlexString?
        var intDraw: SportsFlexString?
        var intLoss: SportsFlexString?
        var intGoalsFor: SportsFlexString?
        var intGoalsAgainst: SportsFlexString?
        var intGoalDifference: SportsFlexString?
        var intPoints: SportsFlexString?
    }

    static func parseTable(_ data: Data, league: SportsLeague, partial: Bool) throws -> SportsTable {
        let root = try JSONDecoder().decode(TableRoot.self, from: data)
        let (columns, emphasis) = SportsInsightClient.columns(league)
        let rows = (root.table?.elements ?? []).enumerated().compactMap { index, row -> SportsTable.Row? in
            guard let name = row.strTeam else { return nil }
            var gd = row.intGoalDifference?.value ?? "–"
            if let n = Int(gd), n > 0 { gd = "+\(n)" }
            let values = [row.intPlayed, row.intWin, row.intDraw, row.intLoss, row.intGoalsFor, row.intGoalsAgainst]
                .map { $0?.value ?? "–" } + [gd, row.intPoints?.value ?? "–"]
            let description = row.strDescription.flatMap { $0.isEmpty ? nil : $0 }
            return SportsTable.Row(rank: row.intRank?.value.flatMap { Int($0) } ?? index + 1,
                                   team: team(id: row.idTeam?.value, name: name, badge: row.strBadge),
                                   values: values, note: description.map(noteName), noteColorHex: description.map(noteColor))
        }
        return SportsTable(league: league, columns: columns,
                           groups: [SportsTable.Group(name: league.name, rows: rows)], emphasis: emphasis, isPartial: partial)
    }

    /// "Promotion - Champions League (League phase)" → "Champions League".
    private static func noteName(_ description: String) -> String {
        let trimmed = description.replacingOccurrences(of: "Promotion - ", with: "")
        return trimmed.components(separatedBy: " (").first ?? trimmed
    }

    private static func noteColor(_ description: String) -> String {
        let lower = description.lowercased()
        if lower.contains("relegation") { return "#FF7F84" }
        if lower.contains("champions league") { return "#81D6AC" }
        if lower.contains("europa") || lower.contains("conference") { return "#B5E7CE" }
        return "#9AA3AD"
    }

    private struct LiveRoot: Decodable { var livescore: SportsLossyArray<Live>? }

    private struct Live: Decodable {
        var strHomeTeam: String?
        var strAwayTeam: String?
        var intHomeScore: SportsFlexString?
        var intAwayScore: SportsFlexString?
        var strStatus: String?
        var strProgress: String?
    }

    static func parseLive(_ data: Data) throws -> [SportsDBLive] {
        let root = try JSONDecoder().decode(LiveRoot.self, from: data)
        return (root.livescore?.elements ?? []).compactMap { live in
            guard let home = live.strHomeTeam, let away = live.strAwayTeam else { return nil }
            return SportsDBLive(home: home, away: away, homeScore: live.intHomeScore?.value, awayScore: live.intAwayScore?.value,
                                status: live.strStatus, progress: live.strProgress)
        }
    }

    /// Live scores applied to the hub's games, matched by team names.
    static func apply(_ live: [SportsDBLive], to fixtures: [SportsFixture]) -> [SportsFixture] {
        guard !live.isEmpty else { return fixtures }
        return fixtures.map { fixture in
            guard fixture.race == nil, fixture.state == .live || fixture.state == .scheduled else { return fixture }
            let homeNames = Set(SportsTeamNames.variants(for: fixture.home, league: fixture.league))
            let awayNames = Set(SportsTeamNames.variants(for: fixture.away, league: fixture.league))
            guard let match = live.first(where: {
                homeNames.contains(SportsText.normalise($0.home)) && awayNames.contains(SportsText.normalise($0.away))
            }) else { return fixture }
            var updated = fixture
            let state = Self.state(status: match.status, postponed: nil, hasScore: match.homeScore != nil)
            guard state == .live || state == .finished else { return fixture }
            updated.state = state
            updated.homeScore = match.homeScore ?? fixture.homeScore
            updated.awayScore = match.awayScore ?? fixture.awayScore
            updated.statusText = state == .finished ? "FT" : liveClock(match.progress, status: match.status)
            return updated
        }
    }
}

/// A live score from TheSportsDB's v2 feed.
struct SportsDBLive: Hashable, Sendable {
    var home: String
    var away: String
    var homeScore: String?
    var awayScore: String?
    var status: String?
    var progress: String?
}
#endif
