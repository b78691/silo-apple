#if os(tvOS)
import Foundation

/// API-Sports football (v3), with the viewer's own key: live match stats
/// for a game ESPN doesn't have. There is no built-in key. Three requests,
/// all through `SportsRequestGate.apiSports`:
///
/// - `status`: the key's plan and today's usage. API-Sports doesn't count
///   it against the daily limit. Asked only when a key is entered or the
///   viewer asks to check it.
/// - `fixtures?live=all`: every live game in one request, to find the one on
///   screen. Asked once per game.
/// - `fixtures?id=`: one game with its events and team statistics in the
///   same response. Asked once per update.
///
/// Failures arrive as HTTP 200 with an `errors` object ("token", "plan",
/// "requests", "rateLimit"), so the body is read before the data.
struct APISportsClient: Sendable {
    static let baseURL = URL(string: "https://v3.football.api-sports.io")!

    var key: String
    var transport: LiveTVTransport = LiveTVURLSessionTransport.shared
    var gate: SportsRequestGate = .apiSports
    var clock: @Sendable () -> Date = { Date() }

    // MARK: Requests

    func liveFixtures() async throws -> (fixtures: [APISportsFixture], quota: APISportsQuota?) {
        let (data, quota) = try await get("fixtures", ["live": "all"])
        return (try Self.parseFixtures(data), quota)
    }

    /// One game with its events and statistics; nil when API-Sports no
    /// longer lists it.
    func match(id: Int) async throws -> (match: APISportsMatch?, quota: APISportsQuota?) {
        let (data, quota) = try await get("fixtures", ["id": String(id)])
        return (try Self.parseMatch(data), quota)
    }

    /// The key's plan and today's usage (not counted by API-Sports).
    static func status(key: String, transport: LiveTVTransport = LiveTVURLSessionTransport.shared,
                       now: Date = Date()) async -> Result<APISportsQuota, APISportsError> {
        let client = APISportsClient(key: key, transport: transport)
        do {
            let (data, _) = try await client.get("status", [:], readQuota: false)
            return .success(try parseStatus(data, now: now))
        } catch let error as APISportsError {
            return .failure(error)
        } catch SportsSourceError.badStatus(let code) where code == 401 || code == 403 {
            return .failure(.badKey)
        } catch {
            return .failure(.unreachable)
        }
    }

    func url(_ path: String, _ query: [String: String]) -> URL {
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    private func get(_ path: String, _ query: [String: String], readQuota: Bool = true) async throws -> (Data, APISportsQuota?) {
        var request = URLRequest(url: url(path, query))
        request.timeoutInterval = 15
        request.setValue("Silo", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "x-apisports-key")
        let (data, response) = try await gate.response(for: request, transport: transport)
        if let error = Self.error(in: data) {
            if error == .rateLimited { await gate.recordFailure(rateLimited: true, retryAfter: 60) }
            throw error
        }
        return (data, readQuota ? Self.quota(from: response, now: clock()) : nil)
    }

    // MARK: Parsing

    private struct Root<Response: Decodable>: Decodable {
        var response: Response?
    }

    private struct ErrorsRoot: Decodable {
        var errors: [String: String]
        private enum Keys: String, CodingKey { case errors }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            // `[]` when there are none, an object when there are.
            errors = (try? container.decode([String: String].self, forKey: .errors)) ?? [:]
        }
    }

    /// The failure API-Sports reports in the body, if any.
    static func error(in data: Data) -> APISportsError? {
        guard let root = try? JSONDecoder().decode(ErrorsRoot.self, from: data), !root.errors.isEmpty else { return nil }
        let keys = Set(root.errors.keys.map { $0.lowercased() })
        if keys.contains("token") || keys.contains("access") { return .badKey }
        if keys.contains("plan") { return .planExcludesSeason }
        if keys.contains("requests") { return .dailyLimit }
        if keys.contains("ratelimit") { return .rateLimited }
        return .refused
    }

    /// Today's requests from the response headers (status calls carry none
    /// worth reading).
    static func quota(from response: HTTPURLResponse, now: Date) -> APISportsQuota? {
        let limit = response.value(forHTTPHeaderField: "x-ratelimit-requests-limit").flatMap { Int($0) }
        let remaining = response.value(forHTTPHeaderField: "x-ratelimit-requests-remaining").flatMap { Int($0) }
        guard limit != nil || remaining != nil else { return nil }
        return APISportsQuota(plan: nil, limit: limit, remaining: remaining, checkedAt: now)
    }

    static func parseStatus(_ data: Data, now: Date) throws -> APISportsQuota {
        // Only the plan and the counts are read; the account's name and
        // email in the same response are left alone.
        struct Status: Decodable {
            struct Subscription: Decodable { var plan: String? }
            struct Requests: Decodable { var current: Int?; var limit_day: Int? }
            var subscription: Subscription?
            var requests: Requests?
        }
        guard let status = (try? JSONDecoder().decode(Root<Status>.self, from: data))?.response else {
            throw APISportsError.refused
        }
        let limit = status.requests?.limit_day
        let used = status.requests?.current
        let remaining = limit.map { max($0 - (used ?? 0), 0) }
        return APISportsQuota(plan: status.subscription?.plan, limit: limit, remaining: remaining, checkedAt: now)
    }

    private struct FixtureDTO: Decodable {
        struct Fixture: Decodable {
            struct Status: Decodable { var short: String?; var elapsed: Int?; var extra: Int? }
            var id: Int
            var status: Status?
        }
        struct League: Decodable { var name: String? }
        struct Team: Decodable { var id: Int?; var name: String?; var logo: String? }
        struct Teams: Decodable { var home: Team; var away: Team }
        struct Goals: Decodable { var home: Int?; var away: Int? }
        var fixture: Fixture
        var league: League?
        var teams: Teams
        var goals: Goals?
        var events: SportsLossyArray<Event>?
        var statistics: SportsLossyArray<TeamStats>?

        struct Event: Decodable {
            struct Time: Decodable { var elapsed: Int?; var extra: Int? }
            struct Ref: Decodable { var id: Int?; var name: String? }
            var time: Time?
            var team: Ref?
            var player: Ref?
            var assist: Ref?
            var type: String?
            var detail: String?
        }

        struct TeamStats: Decodable {
            struct Line: Decodable { var type: String; var value: SportsFlexString? }
            var team: Team?
            var statistics: SportsLossyArray<Line>?
        }

        var summary: APISportsFixture {
            APISportsFixture(id: fixture.id,
                             homeID: teams.home.id ?? 0, home: teams.home.name ?? "", homeLogo: teams.home.logo,
                             awayID: teams.away.id ?? 0, away: teams.away.name ?? "", awayLogo: teams.away.logo,
                             homeGoals: goals?.home, awayGoals: goals?.away,
                             status: fixture.status?.short ?? "", elapsed: fixture.status?.elapsed,
                             extra: fixture.status?.extra, competition: league?.name)
        }
    }

    static func parseFixtures(_ data: Data) throws -> [APISportsFixture] {
        let root = try JSONDecoder().decode(Root<SportsLossyArray<FixtureDTO>>.self, from: data)
        return (root.response?.elements ?? []).map(\.summary)
    }

    static func parseMatch(_ data: Data) throws -> APISportsMatch? {
        let root = try JSONDecoder().decode(Root<SportsLossyArray<FixtureDTO>>.self, from: data)
        guard let dto = root.response?.elements.first else { return nil }
        let fixture = dto.summary
        let plays = (dto.events?.elements ?? []).enumerated().compactMap { index, event in
            play(event, index: index, fixture: fixture)
        }
        return APISportsMatch(fixture: fixture, plays: plays.reversed(),
                              stats: stats(dto.statistics?.elements ?? [], homeID: fixture.homeID))
    }

    private static func play(_ event: FixtureDTO.Event, index: Int, fixture: APISportsFixture) -> SportsPlay? {
        let type = (event.type ?? "").lowercased()
        let detail = (event.detail ?? "").lowercased()
        let kind: SportsPlay.Kind
        switch type {
        case "goal":
            // A missed penalty is listed as a goal event.
            guard !detail.contains("missed") else { return nil }
            kind = .goal
        case "card": kind = detail.contains("red") || detail.contains("second yellow") ? .redCard : .yellowCard
        case "subst": kind = .substitution
        default: return nil
        }
        let minute = event.time?.elapsed.map { m in event.time?.extra.map { "\(m)+\($0)'" } ?? "\(m)'" } ?? ""
        let player = event.player?.name ?? ""
        let other = event.assist?.name
        let title: String
        var sub: String?
        switch kind {
        case .substitution:
            // Which of the two is coming on isn't reliable across feeds, so
            // the line names both without saying.
            title = [player, other].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ⇄ ")
        case .goal:
            title = player
            if detail.contains("own goal") {
                sub = LiveTVText.string("livetv.matchStats.ownGoal", "Own goal")
            } else if detail.contains("penalty") {
                sub = LiveTVText.string("livetv.matchStats.penalty", "Penalty")
            } else if let other, !other.isEmpty {
                sub = LiveTVText.string("livetv.matchStats.assist", "Assist: \(other)")
            }
        default:
            title = player
        }
        guard !title.isEmpty else { return nil }
        let teamID = event.team?.id.map { $0 == fixture.homeID ? "home" : ($0 == fixture.awayID ? "away" : "\($0)") }
        return SportsPlay(id: "as-\(fixture.id)-\(index)", kind: kind, clock: minute, teamID: teamID,
                          title: title, detail: sub, score: nil)
    }

    /// The lines worth a bar, in this order, by API-Sports' names.
    static let statOrder = ["Ball Possession", "Total Shots", "Shots on Goal", "expected_goals", "Corner Kicks",
                            "Fouls", "Offsides", "Goalkeeper Saves", "Passes %"]

    static func statLabel(_ type: String) -> String {
        switch type {
        case "Ball Possession": return LiveTVText.string("livetv.matchStats.possession", "Possession")
        case "Total Shots": return LiveTVText.string("livetv.matchStats.shots", "Shots")
        case "Shots on Goal": return LiveTVText.string("livetv.matchStats.onTarget", "On target")
        case "expected_goals": return LiveTVText.string("livetv.matchStats.xg", "Expected goals")
        case "Corner Kicks": return LiveTVText.string("livetv.matchStats.corners", "Corners")
        case "Fouls": return LiveTVText.string("livetv.matchStats.fouls", "Fouls")
        case "Offsides": return LiveTVText.string("livetv.matchStats.offsides", "Offsides")
        case "Goalkeeper Saves": return LiveTVText.string("livetv.matchStats.saves", "Saves")
        case "Passes %": return LiveTVText.string("livetv.matchStats.passAccuracy", "Pass accuracy")
        default: return type
        }
    }

    private static func stats(_ teams: [FixtureDTO.TeamStats], homeID: Int) -> [SportsStatLine] {
        guard teams.count >= 2 else { return [] }
        let home = teams.first { $0.team?.id == homeID } ?? teams[0]
        let away = teams.first { $0.team?.id != home.team?.id } ?? teams[1]
        func value(_ side: FixtureDTO.TeamStats, _ type: String) -> String? {
            side.statistics?.elements.first { $0.type.caseInsensitiveCompare(type) == .orderedSame }?.value?.value
        }
        return statOrder.compactMap { type in
            let h = value(home, type), a = value(away, type)
            // A line neither side has (expected goals, in many leagues) is left out.
            guard h != nil || a != nil else { return nil }
            return SportsStatLine(id: type, label: statLabel(type), home: h ?? "0", away: a ?? "0",
                                  homeShare: share(h, a))
        }
    }

    /// The home side's part of a bar: 0.5 when neither has any.
    static func share(_ home: String?, _ away: String?) -> Double {
        func number(_ text: String?) -> Double {
            Double((text ?? "").replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
        }
        let h = max(number(home), 0), a = max(number(away), 0)
        return h + a > 0 ? h / (h + a) : 0.5
    }

    static func masked(_ key: String) -> String { SportsDBClient.masked(key) }
}

/// What a request to API-Sports came back with when it failed.
enum APISportsError: Error, Equatable, Sendable {
    /// The key was refused.
    case badKey
    /// The plan doesn't cover this season (the free plan: past seasons only).
    case planExcludesSeason
    /// Today's requests are used up; they come back at 00:00 UTC.
    case dailyLimit
    /// Too many in a minute.
    case rateLimited
    /// Another refusal in the body.
    case refused
    /// No answer.
    case unreachable
}

/// The key's plan and how many of today's requests are left.
struct APISportsQuota: Codable, Equatable, Sendable {
    /// "Free", "Pro" (from the status call only).
    var plan: String?
    var limit: Int?
    var remaining: Int?
    var checkedAt: Date

    var used: Int? {
        guard let limit, let remaining else { return nil }
        return max(limit - remaining, 0)
    }

    /// Whether this was read today (API-Sports' day, UTC); yesterday's counts
    /// say nothing about today.
    func isCurrent(now: Date) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.isDate(checkedAt, inSameDayAs: now)
    }

    /// The next 00:00 UTC, when the day's requests come back.
    static func nextReset(after date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let start = utc.startOfDay(for: date)
        return utc.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }

    /// Fills in what this update doesn't say from an earlier reading.
    func merged(over earlier: APISportsQuota?) -> APISportsQuota {
        var out = self
        if out.plan == nil { out.plan = earlier?.plan }
        if out.limit == nil, let earlier, earlier.isCurrent(now: checkedAt) { out.limit = earlier.limit }
        return out
    }
}

/// A live game in API-Sports' list.
struct APISportsFixture: Equatable, Sendable {
    var id: Int
    var homeID: Int
    var home: String
    var homeLogo: String?
    var awayID: Int
    var away: String
    var awayLogo: String?
    var homeGoals: Int?
    var awayGoals: Int?
    /// API-Sports' short status: 1H, HT, 2H, ET, BT, P, FT…
    var status: String
    var elapsed: Int?
    var extra: Int?
    var competition: String?

    var isFinished: Bool { ["FT", "AET", "PEN", "CANC", "ABD", "AWD", "WO", "PST"].contains(status) }
    var isBreak: Bool { ["HT", "BT", "INT", "SUSP"].contains(status) }

    /// "67'", "45+2'", "HT", "FT".
    var statusText: String {
        switch status {
        case "1H", "2H", "ET", "LIVE":
            guard let elapsed else { return status }
            return extra.map { "\(elapsed)+\($0)'" } ?? "\(elapsed)'"
        case "P": return LiveTVText.string("livetv.matchStats.pens", "Pens")
        case "BT": return LiveTVText.string("livetv.matchStats.etBreak", "ET break")
        default: return status
        }
    }
}

/// One game's events (newest first) and team stats.
struct APISportsMatch: Equatable, Sendable {
    var fixture: APISportsFixture
    var plays: [SportsPlay]
    var stats: [SportsStatLine]
}
#endif
