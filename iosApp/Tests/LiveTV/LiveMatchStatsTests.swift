#if os(tvOS)
import XCTest
@testable import Silo

/// Live match stats: API-Sports' responses and refusals, finding the game
/// from a listing, how often it is asked, and that nothing is asked until
/// the switch is on.
@MainActor
final class LiveMatchStatsTests: XCTestCase {
    private func makeSettings() -> LiveTVSettings {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        // What earlier tests learned from API-Sports doesn't carry over.
        LiveMatchStatsMemory.shared.keyChanged()
        LiveMatchStatsMemory.shared.fixtureIDs = [:]
        return LiveTVSettings(defaults: UserDefaults(suiteName: name)!)
    }

    private let now = ISO8601DateFormatter().date(from: "2026-12-12T18:40:00Z")!

    private static let liveList = """
    {"get":"fixtures","errors":[],"results":2,"response":[
     {"fixture":{"id":111,"status":{"short":"2H","elapsed":67,"extra":null}},"league":{"name":"Championship"},
      "teams":{"home":{"id":1,"name":"Leeds","logo":"l.png"},"away":{"id":2,"name":"Sheffield Utd","logo":"s.png"}},
      "goals":{"home":2,"away":1}},
     {"fixture":{"id":222,"status":{"short":"1H","elapsed":20}},"league":{"name":"Serie B"},
      "teams":{"home":{"id":3,"name":"Bari","logo":null},"away":{"id":4,"name":"Pisa","logo":null}},
      "goals":{"home":0,"away":0}}
    ]}
    """

    private static let match = """
    {"get":"fixtures","errors":[],"results":1,"response":[
     {"fixture":{"id":111,"status":{"short":"2H","elapsed":67,"extra":null}},"league":{"name":"Championship"},
      "teams":{"home":{"id":1,"name":"Leeds","logo":"l.png"},"away":{"id":2,"name":"Sheffield Utd","logo":"s.png"}},
      "goals":{"home":2,"away":1},
      "events":[
       {"time":{"elapsed":12,"extra":null},"team":{"id":1},"player":{"name":"J. Piroe"},"assist":{"name":"W. Gnonto"},"type":"Goal","detail":"Normal Goal"},
       {"time":{"elapsed":30,"extra":null},"team":{"id":2},"player":{"name":"A. Brooks"},"assist":{"name":null},"type":"Card","detail":"Yellow Card"},
       {"time":{"elapsed":44,"extra":2},"team":{"id":2},"player":{"name":"R. Brewster"},"assist":{"name":null},"type":"Goal","detail":"Penalty"},
       {"time":{"elapsed":50,"extra":null},"team":{"id":1},"player":{"name":"J. Piroe"},"type":"Goal","detail":"Missed Penalty"},
       {"time":{"elapsed":61,"extra":null},"team":{"id":1},"player":{"name":"D. James"},"assist":{"name":"B. Aaronson"},"type":"Goal","detail":"Normal Goal"},
       {"time":{"elapsed":66,"extra":null},"team":{"id":2},"player":{"name":"V. Souza"},"assist":{"name":"G. Hamer"},"type":"subst","detail":"Substitution 1"},
       {"time":{"elapsed":66,"extra":null},"team":{"id":2},"player":{"name":"X"},"type":"Var","detail":"Goal cancelled"}
      ],
      "statistics":[
       {"team":{"id":2},"statistics":[{"type":"Ball Possession","value":"42%"},{"type":"Total Shots","value":9},
         {"type":"Shots on Goal","value":3},{"type":"Corner Kicks","value":null},{"type":"Fouls","value":11}]},
       {"team":{"id":1},"statistics":[{"type":"Ball Possession","value":"58%"},{"type":"Total Shots","value":14},
         {"type":"Shots on Goal","value":6},{"type":"Corner Kicks","value":7},{"type":"Fouls","value":8},
         {"type":"expected_goals","value":"1.84"}]}
      ]}
    ]}
    """

    // MARK: Parsing

    func testLiveListBecomesFixtures() throws {
        let list = try APISportsClient.parseFixtures(Data(Self.liveList.utf8))
        XCTAssertEqual(list.map(\.id), [111, 222])
        XCTAssertEqual(list[0].home, "Leeds")
        XCTAssertEqual(list[0].away, "Sheffield Utd")
        XCTAssertEqual(list[0].statusText, "67'")
        XCTAssertEqual(list[0].homeGoals, 2)
    }

    func testMatchBecomesEventsNewestFirstAndStatsInOrder() throws {
        let match = try XCTUnwrap(try APISportsClient.parseMatch(Data(Self.match.utf8)))
        // The missed penalty and the VAR check are left out.
        XCTAssertEqual(match.plays.map(\.clock), ["66'", "61'", "44+2'", "30'", "12'"])
        XCTAssertEqual(match.plays[0].kind, .substitution)
        XCTAssertEqual(match.plays[0].title, "V. Souza ⇄ G. Hamer")
        XCTAssertEqual(match.plays[2].kind, .goal)
        XCTAssertEqual(match.plays[2].detail, "Penalty")
        XCTAssertEqual(match.plays[2].teamID, "away")
        XCTAssertEqual(match.plays[4].detail, "Assist: W. Gnonto")
        XCTAssertEqual(match.plays[4].teamID, "home")
        XCTAssertEqual(match.plays[3].kind, .yellowCard)

        // The home side is found by id even when listed second.
        XCTAssertEqual(match.stats.map(\.id), ["Ball Possession", "Total Shots", "Shots on Goal", "expected_goals",
                                               "Corner Kicks", "Fouls"])
        let possession = match.stats[0]
        XCTAssertEqual(possession.home, "58%")
        XCTAssertEqual(possession.away, "42%")
        XCTAssertEqual(possession.homeShare, 0.58, accuracy: 0.001)
        let xg = match.stats[3]
        XCTAssertEqual(xg.home, "1.84")
        XCTAssertEqual(xg.away, "0", "one side without it shows 0")
        XCTAssertEqual(match.stats[4].away, "0", "a null value is 0")
    }

    func testRefusalsInTheBodyAreRecognised() {
        func error(_ json: String) -> APISportsError? { APISportsClient.error(in: Data(json.utf8)) }
        XCTAssertNil(error(#"{"errors":[],"response":[]}"#))
        XCTAssertEqual(error(#"{"errors":{"token":"Error/Missing application key."},"response":[]}"#), .badKey)
        XCTAssertEqual(error(#"{"errors":{"plan":"Free plans do not have access to this season, try from 2022 to 2024."}}"#),
                       .planExcludesSeason)
        XCTAssertEqual(error(#"{"errors":{"requests":"You have reached the request limit for the day."}}"#), .dailyLimit)
        XCTAssertEqual(error(#"{"errors":{"rateLimit":"Too many requests."}}"#), .rateLimited)
    }

    func testQuotaFromHeadersAndStatus() throws {
        let response = HTTPURLResponse(url: URL(string: "https://x")!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["x-ratelimit-requests-limit": "100", "x-ratelimit-requests-remaining": "71"])!
        let quota = try XCTUnwrap(APISportsClient.quota(from: response, now: now))
        XCTAssertEqual(quota.limit, 100)
        XCTAssertEqual(quota.remaining, 71)
        XCTAssertEqual(quota.used, 29)

        let status = """
        {"errors":[],"response":{"account":{"firstname":"A","email":"a@b.c"},
         "subscription":{"plan":"Free","active":true},"requests":{"current":12,"limit_day":100}}}
        """
        let fromStatus = try APISportsClient.parseStatus(Data(status.utf8), now: now)
        XCTAssertEqual(fromStatus.plan, "Free")
        XCTAssertEqual(fromStatus.remaining, 88)

        // The plan carries over to header readings the same day.
        XCTAssertEqual(quota.merged(over: fromStatus).plan, "Free")
        XCTAssertTrue(quota.isCurrent(now: now.addingTimeInterval(3600)))
        XCTAssertFalse(quota.isCurrent(now: now.addingTimeInterval(86_400)))
        XCTAssertEqual(APISportsQuota.nextReset(after: now), ISO8601DateFormatter().date(from: "2026-12-13T00:00:00Z"))
    }

    // MARK: Finding the game

    func testTeamsFromListingTitles() {
        func pair(_ title: String) -> String? { LiveMatchTitle.teams(in: title).map { "\($0.home)|\($0.away)" } }
        XCTAssertEqual(pair("Leeds v Sheffield Utd"), "Leeds|Sheffield Utd")
        XCTAssertEqual(pair("EFL Championship: Leeds vs Sheffield Utd"), "Leeds|Sheffield Utd")
        XCTAssertEqual(pair("LIVE: Bari vs. Pisa (Serie B)"), "Bari|Pisa")
        XCTAssertEqual(pair("Football - Bari v Pisa - Serie B"), "Bari|Pisa")
        XCTAssertEqual(pair("Celtic - Rangers"), "Celtic|Rangers")
        XCTAssertNil(pair("Match of the Day"))
        XCTAssertNil(pair("Leeds v Leeds"))
    }

    func testNamesMatchAcrossSpellings() {
        XCTAssertTrue(LiveMatchNames.same("Sheffield Utd", "Sheffield United"))
        XCTAssertTrue(LiveMatchNames.same("Man Utd", "Manchester United"))
        XCTAssertTrue(LiveMatchNames.same("Leeds", "Leeds United"))
        XCTAssertTrue(LiveMatchNames.same("Arsenal FC", "Arsenal"))
        XCTAssertFalse(LiveMatchNames.same("Manchester City", "Manchester United"))
        XCTAssertFalse(LiveMatchNames.same("Bari", "Pisa"))
    }

    func testFindsOnlyAnUnambiguousGame() throws {
        let list = try APISportsClient.parseFixtures(Data(Self.liveList.utf8))
        let target = LiveMatchTarget(key: "k", fixture: nil, homeNames: ["Leeds United"], awayNames: ["Sheffield United"],
                                     title: "", allowsAPISports: true)
        XCTAssertEqual(LiveMatchNames.find(target, in: list)?.id, 111)
        // Listed the other way round.
        let swapped = LiveMatchTarget(key: "k", fixture: nil, homeNames: ["Pisa"], awayNames: ["Bari"],
                                      title: "", allowsAPISports: true)
        XCTAssertEqual(LiveMatchNames.find(swapped, in: list)?.id, 222)
        let unknown = LiveMatchTarget(key: "k", fixture: nil, homeNames: ["Leeds"], awayNames: ["Pisa"],
                                      title: "", allowsAPISports: true)
        XCTAssertNil(LiveMatchNames.find(unknown, in: list))
    }

    func testFilmsAreNotGames() {
        var film = LiveTVProgramme(channelKey: "k", start: now, stop: now.addingTimeInterval(7200), title: "Batman v Superman")
        film.genre = .movies
        XCTAssertNil(LiveMatchTarget.make(programme: film))
        film.genre = .sports
        XCTAssertNotNil(LiveMatchTarget.make(programme: film))
    }

    // MARK: How often

    func testAutoSpreadsTheDayOverTheRestOfTheMatch() {
        func fixture(_ status: String, _ elapsed: Int?) -> APISportsFixture {
            APISportsFixture(id: 1, homeID: 1, home: "A", awayID: 2, away: "B", status: status, elapsed: elapsed)
        }
        // 2H at 60': 35 minutes left over 50 - 3 requests ≈ 45 s.
        XCTAssertEqual(LiveMatchStatsPlanner.apiInterval(setting: 0, remaining: 50, fixture: fixture("2H", 60))!,
                       35 * 60 / 47, accuracy: 0.5)
        // Plenty left: never faster than 30 s.
        XCTAssertEqual(LiveMatchStatsPlanner.apiInterval(setting: 0, remaining: 7000, fixture: fixture("1H", 5)), 30)
        // Very little left: never slower than 10 minutes.
        XCTAssertEqual(LiveMatchStatsPlanner.apiInterval(setting: 0, remaining: 5, fixture: fixture("1H", 1)), 600)
        // Half-time waits at least 5 minutes, whatever is chosen.
        XCTAssertEqual(LiveMatchStatsPlanner.apiInterval(setting: 30, remaining: 90, fixture: fixture("HT", 45)), 300)
        // A fixed choice is kept.
        XCTAssertEqual(LiveMatchStatsPlanner.apiInterval(setting: 60, remaining: 90, fixture: fixture("2H", 50)), 60)
        // Nothing to spend: stop.
        XCTAssertNil(LiveMatchStatsPlanner.apiInterval(setting: 0, remaining: 3, fixture: fixture("2H", 50)))
        XCTAssertNil(LiveMatchStatsPlanner.apiInterval(setting: 60, remaining: 2, fixture: fixture("2H", 50)))
    }

    // MARK: Requests

    private func channel() -> LiveTVChannel {
        LiveTVChannel(accountID: "a", streamID: 9, number: 9, name: "Sports 9", iconURL: nil, epgChannelID: nil,
                      categoryID: nil, hasArchive: false, archiveDays: 0, isAdult: false)
    }

    private func programme(_ title: String) -> LiveTVProgramme {
        LiveTVProgramme(channelKey: "9", start: now.addingTimeInterval(-3600), stop: now.addingTimeInterval(3600), title: title)
    }

    private func waitFor(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testNothingIsAskedUntilItIsTurnedOn() async {
        let transport = FakeAPISportsTransport(live: Self.liveList, match: Self.match)
        let stats = LiveMatchStatsController(settings: makeSettings(), apiKey: { "key" }, transport: transport, clock: { self.now })
        // Showing the menu row only looks at the listing.
        XCTAssertNotNil(stats.target(channel: channel(), programme: programme("Leeds v Sheffield Utd")))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(transport.calls, 0)
    }

    func testFindsOnceThenOneRequestPerUpdate() async {
        let transport = FakeAPISportsTransport(live: Self.liveList, match: Self.match, remaining: "70")
        let settings = makeSettings()
        let stats = LiveMatchStatsController(settings: settings, apiKey: { "key" }, transport: transport, clock: { self.now })
        stats.turnOn(channel: channel(), programme: programme("Leeds v Sheffield Utd"))
        await waitFor { stats.snapshot != nil }
        XCTAssertEqual(transport.paths, ["fixtures?live=all", "fixtures?id=111"])
        XCTAssertEqual(transport.lastKey, "key")
        XCTAssertEqual(stats.snapshot?.source, .apiSports)
        XCTAssertEqual(stats.snapshot?.homeScore, "2")
        XCTAssertEqual(stats.quota?.remaining, 70)
        XCTAssertEqual(settings.apiSportsQuota?.remaining, 70)
        stats.turnOff()

        // Opening it again for the same game doesn't look it up again.
        let again = LiveMatchStatsController(settings: settings, apiKey: { "key" }, transport: transport, clock: { self.now })
        again.turnOn(channel: channel(), programme: programme("Leeds v Sheffield Utd"))
        await waitFor { again.snapshot != nil }
        XCTAssertEqual(transport.paths.suffix(1), ["fixtures?id=111"])
        again.turnOff()
    }

    func testAFreePlanStopsWithAMessageAndIsNotAskedAgain() async {
        let refusal = #"{"errors":{"plan":"Free plans do not have access to this season, try from 2022 to 2024."},"response":[]}"#
        let transport = FakeAPISportsTransport(live: refusal, match: refusal)
        let stats = LiveMatchStatsController(settings: makeSettings(), apiKey: { "free" }, transport: transport, clock: { self.now })
        stats.turnOn(channel: channel(), programme: programme("Bari v Pisa"))
        await waitFor { stats.notice != nil }
        XCTAssertEqual(stats.notice, .planExcludesSeason)
        XCTAssertEqual(transport.calls, 1)
        stats.turnOff()
        stats.turnOn(channel: channel(), programme: programme("Bari v Pisa"))
        await waitFor { stats.notice == .planExcludesSeason }
        XCTAssertEqual(transport.calls, 1, "the refusal holds until the key changes")
        stats.turnOff()
    }

    func testAGameNotListedIsSearchedOnce() async {
        let transport = FakeAPISportsTransport(live: Self.liveList, match: Self.match)
        let stats = LiveMatchStatsController(settings: makeSettings(), apiKey: { "key" }, transport: transport, clock: { self.now })
        stats.turnOn(channel: channel(), programme: programme("Celtic v Rangers"))
        await waitFor { stats.notice != nil }
        XCTAssertEqual(stats.notice, .notFound)
        stats.turnOff()
        stats.turnOn(channel: channel(), programme: programme("Celtic v Rangers"))
        await waitFor { stats.notice == .notFound }
        XCTAssertEqual(transport.calls, 1)
        stats.turnOff()
    }

    func testWithoutAKeyAListingIsNotOffered() {
        let stats = LiveMatchStatsController(settings: makeSettings(), apiKey: { nil },
                                             transport: FakeAPISportsTransport(live: "", match: ""), clock: { self.now })
        XCTAssertNil(stats.target(channel: channel(), programme: programme("Leeds v Sheffield Utd")))
    }

    func testSettingsKeepTheLayoutAndInterval() {
        let settings = makeSettings()
        XCTAssertEqual(settings.matchStatsLayout, .panel)
        XCTAssertEqual(settings.apiSportsIntervalSeconds, 0)
        settings.matchStatsLayout = .ticker
        settings.apiSportsIntervalSeconds = 120
        XCTAssertEqual(settings.matchStatsLayout, .ticker)
        XCTAssertEqual(settings.apiSportsIntervalSeconds, 120)
        settings.apiSportsIntervalSeconds = 7
        XCTAssertEqual(settings.apiSportsIntervalSeconds, 0, "not a choice: Auto")
    }
}

private final class FakeAPISportsTransport: LiveTVTransport, @unchecked Sendable {
    let live: String
    let match: String
    let remaining: String?
    private let lock = NSLock()
    private var _paths: [String] = []
    private var _lastKey: String?

    init(live: String, match: String, remaining: String? = nil) {
        self.live = live
        self.match = match
        self.remaining = remaining
    }

    var paths: [String] { lock.withLock { _paths } }
    var calls: Int { paths.count }
    var lastKey: String? { lock.withLock { _lastKey } }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let path = url.lastPathComponent + (url.query.map { "?\($0)" } ?? "")
        lock.withLock {
            _paths.append(path)
            _lastKey = request.value(forHTTPHeaderField: "x-apisports-key")
        }
        var headers: [String: String] = [:]
        if let remaining {
            headers["x-ratelimit-requests-limit"] = "100"
            headers["x-ratelimit-requests-remaining"] = remaining
        }
        let body = url.query?.contains("live=all") == true ? live : match
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        throw URLError(.unsupportedURL)
    }
}
#endif
