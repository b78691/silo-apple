#if os(tvOS)
import Foundation
import os

/// Fixtures and scores from ESPN's public scoreboard (free, no key):
/// `https://site.api.espn.com/apis/site/v2/sports/{sport}/{league}/scoreboard?dates=YYYYMMDD`.
///
/// It is undocumented, so everything about it lives here: one request per
/// league per day (date ranges are refused), and a parser that skips what
/// it doesn't recognise instead of failing the day. Broadcasters in the
/// response are US-only and not used; channels come from the provider's
/// own guide (`SportsMatcher`). None of these requests go to the IPTV
/// provider, so the provider's request budget is untouched.
struct SportsScoreboardClient: Sendable {
    var transport: LiveTVTransport = LiveTVURLSessionTransport.shared
    var gate: SportsRequestGate = .espn
    var baseURL = URL(string: "https://site.api.espn.com/apis/site/v2/sports")!

    /// ESPN files a day's games under the US Eastern date.
    static let feedTimeZone = TimeZone(identifier: "America/New_York")!

    static func dayString(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = feedTimeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func url(league: SportsLeague, day: String) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(league.espnPath).appendingPathComponent("scoreboard"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "dates", value: day), URLQueryItem(name: "limit", value: "200")]
        return components.url!
    }

    /// One league-day, through ESPN's shared request budget
    /// (`SportsRequestGate.espn`). A generic client name: nothing about the
    /// viewer goes to ESPN.
    func fixtures(league: SportsLeague, day: String) async throws -> [SportsFixture] {
        let data = try await SportsHTTP.get(url(league: league, day: day), gate: gate, transport: transport)
        return try Self.parse(data, league: league)
    }

    // MARK: Parsing

    private struct Feed: Decodable {
        var events: [Event]?
    }

    private struct Event: Decodable {
        var id: String
        var date: String
        var shortName: String?
        /// UFC: "UFC 310: Pantoja vs. Asakura".
        var name: String?
        var competitions: [Competition]?
        var status: Status?
        /// Formula 1: the track.
        var circuit: Venue?
    }

    private struct Competition: Decodable {
        var id: String?
        /// Formula 1: each session has its own start.
        var date: String?
        var type: SessionType?
        var competitors: [Competitor]?
        var status: Status?
        var venue: Venue?
        /// UFC: which part of the card a bout is on ("main", "prelims").
        var cardSegment: CardSegment?
    }

    private struct SessionType: Decodable {
        var abbreviation: String?
        var text: String?
    }

    private struct CardSegment: Decodable {
        var name: String?
        var description: String?
    }

    private struct Venue: Decodable {
        var fullName: String?
        var address: Address?
    }

    private struct Address: Decodable { var city: String? }

    private struct Competitor: Decodable {
        var homeAway: String?
        var score: String?
        var team: Team?
        /// Formula 1: the driver and their place.
        var order: Int?
        var athlete: Athlete?
        /// UFC: the fighter's id, and whether they won the bout.
        var id: String?
        var winner: Bool?
    }

    private struct Athlete: Decodable {
        var displayName: String?
        var fullName: String?
        var shortName: String?
        /// UFC: the fighter's country flag.
        var flag: Link?
    }

    private struct Link: Decodable { var href: String? }

    private struct Team: Decodable {
        var id: String?
        var displayName: String?
        var shortDisplayName: String?
        var name: String?
        var abbreviation: String?
        var location: String?
        var color: String?
        var alternateColor: String?
        var logo: String?
    }

    private struct Status: Decodable {
        var type: StatusType?
        /// UFC: the round a bout is in or ended in, and how it ended.
        var period: Int?
        var result: Result?
    }

    private struct Result: Decodable {
        var displayName: String?
        var shortDisplayName: String?
    }

    private struct StatusType: Decodable {
        var name: String?
        var state: String?
        var completed: Bool?
        var shortDetail: String?
    }

    static func parse(_ data: Data, league: SportsLeague) throws -> [SportsFixture] {
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        if league.isMotorsport {
            return (feed.events ?? []).flatMap { sessions(from: $0, league: league) }
        }
        if league.isCombat {
            return (feed.events ?? []).compactMap { card(from: $0, league: league) }
        }
        return (feed.events ?? []).compactMap { fixture(from: $0, league: league) }
    }

    private static func fixtureState(of statusType: StatusType?) -> SportsFixture.State {
        state(name: statusType?.name, code: statusType?.state)
    }

    /// ESPN's status (`STATUS_FULL_TIME`, and `pre`, `in` or `post`) as a state.
    static func state(name: String?, code: String?) -> SportsFixture.State {
        let name = name ?? ""
        switch code {
        case "in": return .live
        case "post":
            return name.contains("POSTPONED") || name.contains("CANCELED") || name.contains("CANCELLED")
                ? .postponed : .finished
        default:
            return name.contains("POSTPONED") ? .postponed : .scheduled
        }
    }

    /// A Formula 1 weekend: one fixture per session (practice, sprint
    /// qualifying, sprint, qualifying, race), each with its own start and the
    /// top three once it starts. Both "teams" are the Grand Prix.
    private static func sessions(from event: Event, league: SportsLeague) -> [SportsFixture] {
        let grandPrix = SportsRace.grandPrixName(event.shortName ?? "Grand Prix")
        let circuit = event.circuit ?? event.competitions?.first?.venue
        let team = SportsRace.team(grandPrix: grandPrix, city: circuit?.address?.city)
        return (event.competitions ?? []).compactMap { session in
            guard let start = parseDate(session.date ?? event.date) else { return nil }
            let code = session.type?.abbreviation ?? "Race"
            let statusType = session.status?.type
            let state = fixtureState(of: statusType)
            let leaders = state == .live || state == .finished
                ? (session.competitors ?? []).sorted { ($0.order ?? .max) < ($1.order ?? .max) }.prefix(3)
                    .compactMap { $0.athlete?.shortName ?? $0.athlete?.displayName }
                : []
            return SportsFixture(
                id: "\(league.rawValue):\(session.id ?? "\(event.id)-\(code)")", league: league, kickoff: start,
                home: team, away: team, state: state,
                statusText: state == .live ? statusType?.shortDetail : (state == .finished ? "Final" : nil),
                homeScore: nil, awayScore: nil, venue: circuit?.fullName,
                race: SportsRace(grandPrix: grandPrix, session: code, leaders: leaders)
            )
        }
    }

    /// A UFC event: one fixture for the whole card, named by its main event
    /// (the last bout, the one starting latest). It starts when the main
    /// card does, as guides list it; it is live while any bout is, and
    /// finished when every bout is. The main event's fighters stand for the
    /// two teams, "W" and "L" their scores once it is decided.
    private static func card(from event: Event, league: SportsLeague) -> SportsFixture? {
        let bouts = (event.competitions ?? []).enumerated().compactMap { index, bout -> (Int, Date, Competition)? in
            guard let start = parseDate(bout.date ?? event.date) else { return nil }
            return (index, start, bout)
        }.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
        guard let main = bouts.last?.2,
              let fighters = main.competitors, fighters.count == 2 else { return nil }
        let corners = fighters.sorted { ($0.order ?? .max) < ($1.order ?? .max) }
        func fighter(_ side: Competitor, red: Bool) -> SportsTeam? {
            guard let athlete = side.athlete,
                  let name = athlete.displayName ?? athlete.fullName, !name.isEmpty else { return nil }
            return SportsFight.fighter(id: side.id ?? name, name: name,
                                       surname: SportsFight.surname(shortName: athlete.shortName, displayName: name),
                                       flagURL: athlete.flag?.href, redCorner: red)
        }
        guard let red = fighter(corners[0], red: true), let blue = fighter(corners[1], red: false) else { return nil }

        // The main card: the first bout ESPN files under it, or else the
        // last five (a numbered event's main card is five bouts).
        func isMainCard(_ bout: Competition) -> Bool {
            guard let segment = bout.cardSegment else { return false }
            return [segment.name, segment.description].contains { $0?.lowercased().hasPrefix("main") == true }
        }
        let start = (bouts.first { isMainCard($0.2) } ?? bouts[max(0, bouts.count - 5)]).1

        let states = bouts.map { fixtureState(of: ($0.2.status ?? event.status)?.type) }
        let state: SportsFixture.State
        if states.contains(.live) || fixtureState(of: event.status?.type) == .live {
            state = .live
        } else if states.allSatisfy({ $0 == .postponed }) {
            state = .postponed
        } else if states.allSatisfy({ $0 == .finished || $0 == .postponed }) {
            state = .finished
        } else if states.contains(.finished) {
            state = .live // between bouts
        } else {
            state = .scheduled
        }

        let mainDone = fixtureState(of: (main.status ?? event.status)?.type) == .finished
        var scores: (String, String)?
        var method: String?
        if mainDone {
            // No winner: a draw or a no contest.
            switch corners.firstIndex(where: { $0.winner == true }) {
            case 0: scores = ("W", "L")
            case 1: scores = ("L", "W")
            default: scores = ("D", "D")
            }
            let how = main.status?.result?.shortDisplayName ?? main.status?.result?.displayName
            let round = main.status?.period.map { "R\($0)" }
            let text = [how, round].compactMap { $0 }.joined(separator: " · ")
            method = text.isEmpty ? nil : text
        }
        let statusText: String?
        switch state {
        case .live:
            let done = states.filter { $0 == .finished }.count
            statusText = LiveTVText.string("livetv.sports.ufc.bout", "Fight \(min(done + 1, bouts.count)) of \(bouts.count)")
        case .finished: statusText = "Final"
        default: statusText = nil
        }
        let division = [main.type?.text, main.type?.abbreviation].compactMap { $0 }
            .first { $0.lowercased().contains("weight") }
            .map { $0.components(separatedBy: " - ").first ?? $0 }
        let eventName = event.name.map(SportsFight.eventName) ?? event.shortName ?? "UFC"
        return SportsFixture(
            id: "\(league.rawValue):\(event.id)", league: league, kickoff: start, home: red, away: blue,
            state: state, statusText: statusText,
            homeScore: scores?.0, awayScore: scores?.1,
            venue: (main.venue ?? event.circuit)?.fullName,
            fight: SportsFight(event: eventName, weightClass: division, bouts: bouts.count, method: method)
        )
    }

    private static func fixture(from event: Event, league: SportsLeague) -> SportsFixture? {
        guard let kickoff = parseDate(event.date),
              let competition = event.competitions?.first,
              let competitors = competition.competitors,
              let homeSide = competitors.first(where: { $0.homeAway == "home" }),
              let awaySide = competitors.first(where: { $0.homeAway == "away" }),
              let home = team(homeSide.team), let away = team(awaySide.team)
        else { return nil }
        let statusType = (competition.status ?? event.status)?.type
        let state = fixtureState(of: statusType)
        let hasScore = state == .live || state == .finished
        return SportsFixture(
            id: "\(league.rawValue):\(event.id)", league: league, kickoff: kickoff, home: home, away: away,
            state: state, statusText: state == .scheduled ? nil : statusType?.shortDetail,
            homeScore: hasScore ? homeSide.score : nil, awayScore: hasScore ? awaySide.score : nil,
            venue: competition.venue?.fullName
        )
    }

    private static func team(_ team: Team?) -> SportsTeam? {
        guard let team, let name = team.displayName ?? team.name, !name.isEmpty else { return nil }
        let abbreviation = team.abbreviation ?? String(name.prefix(3)).uppercased()
        return SportsTeam(id: team.id ?? name, name: name, shortName: team.shortDisplayName ?? name,
                          abbreviation: abbreviation, location: team.location,
                          colorHex: team.color, alternateColorHex: team.alternateColor, logoURL: team.logo)
    }

    /// `2026-12-12T15:00Z` (no seconds) and full ISO 8601 both occur.
    static func parseDate(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        if let date = full.date(from: text) { return date }
        let short = DateFormatter()
        short.locale = Locale(identifier: "en_US_POSIX")
        short.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mmX", "yyyy-MM-dd'T'HH:mm:ssX"] {
            short.dateFormat = format
            if let date = short.date(from: text) { return date }
        }
        return nil
    }
}

/// Each league's days, kept on disk so the hub opens at once with the last
/// fixtures and a reopen inside the refresh time makes no request.
actor SportsFixtureCache {
    static let shared = SportsFixtureCache()

    private struct Entry: Codable {
        var fetchedAt: Date
        var fixtures: [SportsFixture]
    }

    private let directory: URL
    private var memory: [String: Entry] = [:]
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Sports")

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveTV", isDirectory: true).appendingPathComponent("Sports", isDirectory: true)
    }

    private func key(_ league: SportsLeague, _ day: String) -> String { "\(league.rawValue)-\(day)" }

    private func file(_ key: String) -> URL { directory.appendingPathComponent("\(key).json") }

    func cached(league: SportsLeague, day: String) -> (fixtures: [SportsFixture], fetchedAt: Date)? {
        let key = key(league, day)
        if let entry = memory[key] { return (entry.fixtures, entry.fetchedAt) }
        guard let data = try? Data(contentsOf: file(key)),
              let entry = try? JSONDecoder().decode(Entry.self, from: data) else { return nil }
        memory[key] = entry
        return (entry.fixtures, entry.fetchedAt)
    }

    func store(_ fixtures: [SportsFixture], league: SportsLeague, day: String, at date: Date) {
        let key = key(league, day)
        let entry = Entry(fetchedAt: date, fixtures: fixtures)
        memory[key] = entry
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(entry).write(to: file(key), options: .atomic)
        } catch {
            Self.logger.info("Sports cache not written: \(String(describing: error), privacy: .public)")
        }
    }

    /// Drops days outside the window the hub shows.
    func prune(keeping days: Set<String>) {
        memory = memory.filter { key, _ in days.contains(where: { key.hasSuffix("-\($0)") }) }
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for url in files where !days.contains(where: { url.lastPathComponent.hasSuffix("-\($0).json") }) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
#endif
