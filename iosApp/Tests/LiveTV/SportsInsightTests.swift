#if os(tvOS)
import XCTest
@testable import Silo

/// Sports hub extras: ESPN's summary, standings, rankings and schedules,
/// TheSportsDB as the fallback, the request gate that keeps both polite,
/// and when each is asked for again.
final class SportsInsightTests: XCTestCase {
    private let kickoff = ISO8601DateFormatter().date(from: "2026-12-12T17:30:00Z")!

    private func team(_ id: String, _ name: String) -> SportsTeam {
        SportsTeam(id: id, name: name, shortName: name, abbreviation: String(name.prefix(3)).uppercased())
    }

    private func fixture(league: SportsLeague = .premierLeague, state: SportsFixture.State = .live) -> SportsFixture {
        SportsFixture(id: "\(league.rawValue):401", league: league, kickoff: kickoff,
                      home: team("359", "Arsenal"), away: team("363", "Chelsea"), state: state)
    }

    // MARK: Summary

    func testFootballSummaryBecomesTimelineStatsFormAndMeetings() throws {
        let json = """
        {"keyEvents":[
          {"id":"1","type":{"type":"kickoff","text":"Kickoff"},"clock":{"value":0,"displayValue":"0'"}},
          {"id":"2","type":{"type":"goal","text":"Goal"},"clock":{"value":720,"displayValue":"12'"},"scoringPlay":true,
           "team":{"id":"359"},"participants":[{"athlete":{"displayName":"Kai Havertz"}},{"athlete":{"displayName":"Bukayo Saka"}}]},
          {"id":"3","type":{"type":"yellow-card","text":"Yellow Card"},"clock":{"value":1900,"displayValue":"32'"},
           "team":{"id":"359"},"participants":[{"athlete":{"displayName":"Declan Rice"}}]},
          {"id":"4","type":{"type":"penalty---scored","text":"Penalty - Scored"},"clock":{"value":2640,"displayValue":"44'"},
           "scoringPlay":true,"team":{"id":"363"},"participants":[{"athlete":{"displayName":"Cole Palmer"}}]},
          {"id":"5","type":{"type":"substitution","text":"Substitution"},"clock":{"value":4000,"displayValue":"67'"},
           "team":{"id":"359"},"participants":[{"athlete":{"displayName":"Leandro Trossard"}},{"athlete":{"displayName":"Gabriel Martinelli"}}]},
          "not an event"
        ],
        "boxscore":{"teams":[
          {"homeAway":"home","team":{"id":"359"},"statistics":[
            {"name":"possessionPct","label":"Possession","displayValue":"58.2"},{"name":"totalShots","label":"SHOTS","displayValue":"14"},
            {"name":"accuratePasses","displayValue":"445"},{"name":"totalPasses","displayValue":"500"}]},
          {"homeAway":"away","team":{"id":"363"},"statistics":[
            {"name":"possessionPct","label":"Possession","displayValue":"41.8"},{"name":"totalShots","label":"SHOTS","displayValue":"9"},
            {"name":"accuratePasses","displayValue":"336"},{"name":"totalPasses","displayValue":"400"}]}]},
        "lastFiveGames":[{"team":{"id":"359"},"events":[
          {"gameResult":"W","atVs":"vs","score":"2-0","gameDate":"2026-12-06T15:00Z","opponent":{"displayName":"Tottenham","abbreviation":"TOT"}},
          {"gameResult":"L","atVs":"@","score":"0-1","gameDate":"2026-11-29T15:00Z","opponent":{"displayName":"Newcastle","abbreviation":"NEW"}}]}],
        "seasonseries":[{"type":"head-to-head","summary":"ARS leads series 1-0","events":[
          {"id":"9","date":"2026-04-11T11:30:00Z","status":"post","competitors":[
            {"homeAway":"home","team":{"id":"359","displayName":"Arsenal","abbreviation":"ARS"},"score":"2"},
            {"homeAway":"away","team":{"id":"363","displayName":"Chelsea","abbreviation":"CHE"},"score":"0"}],
           "competitionName":"2025-26 English Premier League"},
          {"id":"10","date":"2027-04-11T11:30:00Z","status":"pre","competitors":[]}]}],
        "predictor":"not an object"
        }
        """
        let details = try SportsInsightClient.parseSummary(Data(json.utf8), fixture: fixture())

        XCTAssertEqual(details.plays.map(\.kind), [.substitution, .goal, .yellowCard, .goal], "newest first, kick-off left out")
        XCTAssertEqual(details.plays[1].title, "Cole Palmer (pen)")
        XCTAssertEqual(details.plays[1].score, "1–1", "the score after each goal, home first")
        XCTAssertEqual(details.plays[3].detail, "Assist: Bukayo Saka")
        XCTAssertEqual(details.plays[0].title, "Leandro Trossard on for Gabriel Martinelli")

        XCTAssertEqual(details.stats.first?.home, "58.2%")
        XCTAssertEqual(details.stats.first?.label, "Possession")
        let passes = try XCTUnwrap(details.stats.first { $0.id == "passAccuracy" })
        XCTAssertEqual(passes.home, "89%")
        XCTAssertEqual(passes.away, "84%")
        XCTAssertEqual(details.stats.first { $0.id == "totalShots" }?.homeShare ?? 0, 14.0 / 23, accuracy: 0.001)

        XCTAssertEqual(details.form.first?.games.map(\.result), ["L", "W"], "oldest first, newest on the right")
        XCTAssertEqual(details.form.first?.games.last?.venue, "v")
        XCTAssertEqual(details.meetings.count, 1, "only games that were played")
        XCTAssertEqual(details.meetings.first?.winnerID, "359")
        XCTAssertEqual(details.seriesSummary, "ARS leads series 1-0")
        XCTAssertNil(details.homeWinChance, "a field in an unexpected shape is dropped, not fatal")
    }

    func testNorthAmericanSummaryHasScoringPlaysPredictorAndInjuries() throws {
        let json = """
        {"scoringPlays":[
          {"id":"a","type":{"text":"Passing Touchdown"},"text":"Lamb 67 Yd pass from Prescott","awayScore":7,"homeScore":0,
           "period":{"number":1},"clock":{"displayValue":"13:32"},"team":{"id":"363"}},
          {"id":"b","type":{"text":"Field Goal"},"text":"Aubrey 45 Yd FG","awayScore":7,"homeScore":3,
           "period":{"number":5},"clock":{"displayValue":"2:00"},"team":{"id":"359"}}],
         "predictor":{"homeTeam":{"gameProjection":"82.8"},"awayTeam":{"gameProjection":"17.2"}},
         "injuries":[{"team":{"id":"359"},"injuries":[{"status":"Out","athlete":{"shortName":"T. Jerome","position":{"abbreviation":"G"}}}]}]}
        """
        let details = try SportsInsightClient.parseSummary(Data(json.utf8), fixture: fixture(league: .nfl))
        XCTAssertEqual(details.plays.map(\.clock), ["OT 2:00", "Q1 13:32"])
        XCTAssertEqual(details.plays.last?.title, "Passing Touchdown")
        XCTAssertEqual(details.plays.last?.score, "0–7", "home first")
        XCTAssertEqual(details.homeWinChance, 82.8)
        XCTAssertEqual(details.injuries.first?.name, "T. Jerome")
        XCTAssertEqual(details.injuries.first?.position, "G")
    }

    func testPeriodLabels() {
        XCTAssertEqual(SportsInsightClient.periodLabel(3, league: .nba), "Q3")
        XCTAssertEqual(SportsInsightClient.periodLabel(2, league: .nhl), "P2")
        XCTAssertEqual(SportsInsightClient.periodLabel(2, league: .collegeBasketball), "H2")
        XCTAssertEqual(SportsInsightClient.periodLabel(5, league: .nba), "OT")
    }

    // MARK: Tables

    func testFootballStandingsKeepTheirZones() throws {
        let json = """
        {"name":"English Premier League","children":[{"name":"2026-27 English Premier League","standings":{"entries":[
          {"team":{"id":"359","displayName":"Arsenal","shortDisplayName":"Arsenal","abbreviation":"ARS",
                   "logos":[{"href":"https://a.espncdn.com/i/teamlogos/soccer/500/359.png"}]},
           "note":{"color":"#81D6AC","description":"Champions League"},
           "stats":[{"name":"gamesPlayed","displayValue":"14"},{"name":"wins","displayValue":"9"},{"name":"ties","displayValue":"4"},
                    {"name":"losses","displayValue":"1"},{"name":"pointsFor","displayValue":"21"},{"name":"pointsAgainst","displayValue":"11"},
                    {"name":"pointDifferential","displayValue":"+10"},{"name":"points","displayValue":"31"},{"name":"rank","value":1}]},
          {"team":{"id":"366","displayName":"Sunderland","abbreviation":"SUN"},
           "stats":[{"name":"points","displayValue":"13"},{"name":"rank","value":2}]}]}}]}
        """
        let table = try SportsInsightClient.parseStandings(Data(json.utf8), league: .premierLeague)
        XCTAssertEqual(table.groups.count, 1)
        let first = try XCTUnwrap(table.groups.first?.rows.first)
        XCTAssertEqual(first.team.logoURL, "https://a.espncdn.com/i/teamlogos/soccer/500/359.png")
        XCTAssertEqual(first.values, ["14", "9", "4", "1", "21", "11", "+10", "31"])
        XCTAssertEqual(first.note, "Champions League")
        XCTAssertEqual(table.columns[table.emphasis!].label, "Pts")
        XCTAssertEqual(table.groups[0].rows[1].values.last, "13")
        XCTAssertEqual(table.groups[0].rows[1].values.first, "–", "a missing stat is a dash")
        XCTAssertEqual(table.standingLine(teamID: "359"), "1st · 31 pts")
    }

    func testConferencesAreGroupsInSeedOrder() throws {
        let json = """
        {"children":[
          {"name":"Eastern Conference","standings":{"entries":[
            {"team":{"id":"2","displayName":"Boston Celtics"},"stats":[{"name":"wins","value":10},{"name":"losses","value":14},{"name":"playoffSeed","value":9}]},
            {"team":{"id":"18","displayName":"New York Knicks"},"stats":[{"name":"wins","value":18},{"name":"losses","value":7},{"name":"playoffSeed","value":1}]}]}},
          {"name":"Western Conference","standings":{"entries":[
            {"team":{"id":"13","displayName":"Los Angeles Lakers"},"stats":[{"name":"playoffSeed","value":3}]}]}}]}
        """
        let table = try SportsInsightClient.parseStandings(Data(json.utf8), league: .nba)
        XCTAssertEqual(table.groups.map(\.name), ["Eastern Conference", "Western Conference"])
        XCTAssertEqual(table.groups[0].rows.map(\.team.id), ["18", "2"], "sorted by seed")
        XCTAssertEqual(table.groups[0].rows[0].values.prefix(2), ["18", "7"], "numbers without a display value still show")
        XCTAssertEqual(table.standingLine(teamID: "18"), "18-7")
    }

    func testCollegeTableIsTheAPPoll() throws {
        let json = """
        {"rankings":[{"name":"AP Top 25","ranks":[
          {"current":2,"previous":3,"points":1400,"recordSummary":"9-1","team":{"id":"150","location":"Duke","name":"Blue Devils","abbreviation":"DUKE"}},
          {"current":1,"previous":1,"points":1497,"recordSummary":"10-0","team":{"id":"248","location":"Houston","name":"Cougars","abbreviation":"HOU"}}]},
          {"name":"Coaches Poll","ranks":[]}]}
        """
        let table = try SportsInsightClient.parseRankings(Data(json.utf8))
        let rows = try XCTUnwrap(table.groups.first?.rows)
        XCTAssertEqual(rows.map(\.rank), [1, 2])
        XCTAssertEqual(rows[0].team.name, "Houston Cougars")
        XCTAssertEqual(rows[0].team.shortName, "Houston")
        XCTAssertEqual(rows[0].values, ["10-0", "1497", "1"])
    }

    // MARK: Schedules

    func testScheduleReadsScoreObjectsAndSplitsResults() throws {
        let json = """
        {"events":[
          {"id":"1","date":"2026-12-06T15:00Z","league":{"abbreviation":"Premier League"},"competitions":[{
            "status":{"type":{"name":"STATUS_FULL_TIME","state":"post","shortDetail":"FT"}},
            "competitors":[
              {"homeAway":"home","team":{"id":"370","displayName":"Fulham"},"score":{"value":0,"displayValue":"0"}},
              {"homeAway":"away","team":{"id":"359","displayName":"Arsenal"},"score":{"value":2,"displayValue":"2"}}]}]},
          {"id":"2","date":"2026-12-16T20:00Z","league":{"abbreviation":"EFL Cup"},"competitions":[{
            "status":{"type":{"name":"STATUS_SCHEDULED","state":"pre"}},
            "competitors":[
              {"homeAway":"home","team":{"id":"349","displayName":"AFC Bournemouth"}},
              {"homeAway":"away","team":{"id":"359","displayName":"Arsenal"}}]}]}]}
        """
        let fixtures = try SportsInsightClient.parseSchedule(Data(json.utf8), league: .premierLeague)
        XCTAssertEqual(fixtures.count, 2)
        XCTAssertEqual(fixtures[0].awayScore, "2")
        XCTAssertEqual(fixtures[0].result(for: "359"), "W")
        XCTAssertNil(fixtures[0].competition, "the league's own games carry no competition")
        XCTAssertEqual(fixtures[1].competition, "EFL Cup")
        let split = SportsInsightClient.split(fixtures + fixtures, now: kickoff)
        XCTAssertEqual(split.upcoming.map(\.id), ["premierLeague:2"], "each game once")
        XCTAssertEqual(split.results.map(\.id), ["premierLeague:1"])
    }

    func testFollowingAClubStarsItsGamesInEveryFootballCompetition() {
        let arsenal = SportsFavourite(league: .premierLeague, team: team("359", "Arsenal"))
        XCTAssertTrue(arsenal.plays(in: fixture(league: .championsLeague)))
        XCTAssertFalse(arsenal.plays(in: fixture(league: .nba)), "ESPN ids repeat across sports")
        XCTAssertFalse(SportsFavourite(league: .premierLeague, team: team("1", "Other")).plays(in: fixture()))
    }

    // MARK: TheSportsDB

    func testSportsDBEventsAndTable() throws {
        let events = """
        {"events":[
          {"idEvent":"2494142","strTimestamp":"2026-12-13T14:00:00","strHomeTeam":"Arsenal","strAwayTeam":"Bournemouth",
           "idHomeTeam":"133604","idAwayTeam":"134301","intHomeScore":null,"intAwayScore":null,"strStatus":"Not Started",
           "strHomeTeamBadge":"https://r2.thesportsdb.com/images/media/team/badge/uyh.png"},
          {"idEvent":"2","strTimestamp":"2026-12-13T12:30:00","strHomeTeam":"Leeds","strAwayTeam":"Burnley",
           "intHomeScore":"1","intAwayScore":"0","strStatus":"2H","strProgress":"67"}]}
        """
        let fixtures = try SportsDBClient.parseEvents(Data(events.utf8), league: .premierLeague)
        XCTAssertEqual(fixtures.count, 2)
        XCTAssertEqual(fixtures[0].id, "premierLeague:sdb-2494142")
        XCTAssertEqual(fixtures[0].kickoff, ISO8601DateFormatter().date(from: "2026-12-13T14:00:00Z"), "UTC without a zone")
        XCTAssertEqual(fixtures[0].state, .scheduled)
        XCTAssertEqual(fixtures[0].home.logoURL, "https://r2.thesportsdb.com/images/media/team/badge/uyh.png/small")
        XCTAssertEqual(fixtures[1].state, .live)
        XCTAssertEqual(fixtures[1].statusText, "67'")
        XCTAssertNil(try SportsDBClient.parseEvents(Data(#"{"events":null}"#.utf8), league: .nba).first)

        let table = """
        {"table":[{"intRank":"1","idTeam":"133604","strTeam":"Arsenal","strBadge":"https://x/badge.png/tiny",
          "strDescription":"Promotion - Champions League (League phase)","intPlayed":"14","intWin":"9","intDraw":"4","intLoss":"1",
          "intGoalsFor":"21","intGoalsAgainst":"11","intGoalDifference":"10","intPoints":"31"}]}
        """
        let parsed = try SportsDBClient.parseTable(Data(table.utf8), league: .premierLeague, partial: true)
        let row = try XCTUnwrap(parsed.groups.first?.rows.first)
        XCTAssertEqual(row.values, ["14", "9", "4", "1", "21", "11", "+10", "31"])
        XCTAssertEqual(row.note, "Champions League")
        XCTAssertEqual(row.team.logoURL, "https://x/badge.png/tiny")
        XCTAssertTrue(parsed.isPartial)
    }

    func testSportsDBURLs() {
        let free = SportsDBClient()
        XCTAssertEqual(free.dayURL(league: .premierLeague, day: "20261213")?.absoluteString,
                       "https://www.thesportsdb.com/api/v1/json/123/eventsday.php?d=2026-12-13&l=4328")
        XCTAssertNil(free.dayURL(league: .collegeBasketball, day: "20261213"))
        XCTAssertNil(free.tableURL(.nba), "TheSportsDB tables are football only")
        XCTAssertNil(free.liveURL(.premierLeague), "live scores need the viewer's own key")
        XCTAssertEqual(SportsDBClient(key: "abc").liveURL(.nba)?.absoluteString,
                       "https://www.thesportsdb.com/api/v2/json/livescore/4387")
    }

    func testSportsDBLiveScoresMatchByTeamName() {
        let games = [fixture(state: .live)]
        let live = [SportsDBLive(home: "Arsenal", away: "Chelsea", homeScore: "3", awayScore: "1", status: "2H", progress: "80")]
        let updated = SportsDBClient.apply(live, to: games)
        XCTAssertEqual(updated[0].homeScore, "3")
        XCTAssertEqual(updated[0].statusText, "80'")
        let other = [SportsDBLive(home: "Leeds", away: "Burnley", homeScore: "1", awayScore: "0", status: "2H", progress: "80")]
        XCTAssertEqual(SportsDBClient.apply(other, to: games), games)
    }

    // MARK: Request budget

    func testGatePausesAfterPushBackAndClearsOnSuccess() async {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let gate = SportsRequestGate(name: "test", maxConcurrent: 2, perMinute: 10, clock: { now })
        await gate.recordFailure(rateLimited: false, retryAfter: nil)
        await gate.recordFailure(rateLimited: false, retryAfter: nil)
        var paused = await gate.isPaused
        XCTAssertFalse(paused, "two failures are a blip")
        await gate.recordFailure(rateLimited: false, retryAfter: nil)
        paused = await gate.isPaused
        XCTAssertTrue(paused, "three in a row pause it")
        await gate.recordSuccess()
        paused = await gate.isPaused
        XCTAssertFalse(paused)
        await gate.recordFailure(rateLimited: true, retryAfter: 300)
        let until = await gate.pausedUntil
        XCTAssertEqual(until, now.addingTimeInterval(300), "Retry-After wins when longer")
        XCTAssertEqual(SportsRequestGate.backoff(afterFailures: 1), 60)
        XCTAssertEqual(SportsRequestGate.backoff(afterFailures: 3), 240)
        XCTAssertEqual(SportsRequestGate.backoff(afterFailures: 9), 600)
    }

    func testAPausedSourceIsNotAsked() async throws {
        let transport = FakeSportsTransport(status: 429)
        let gate = SportsRequestGate(name: "test", maxConcurrent: 1, perMinute: 10)
        let request = URLRequest(url: URL(string: "https://example.invalid/x")!)
        do {
            _ = try await gate.data(for: request, transport: transport)
            XCTFail("429 throws")
        } catch {
            XCTAssertEqual(error as? SportsSourceError, .rateLimited)
        }
        do {
            _ = try await gate.data(for: request, transport: transport)
            XCTFail("paused")
        } catch {
            XCTAssertEqual(error as? SportsSourceError, .paused)
        }
        XCTAssertEqual(transport.calls, 1, "nothing is sent while paused")
        await gate.resume()
        transport.status = 200
        let data = try await gate.data(for: request, transport: transport)
        XCTAssertEqual(data, Data("{}".utf8))
    }

    func testANotFoundDoesNotPauseTheSource() async {
        let transport = FakeSportsTransport(status: 404)
        let gate = SportsRequestGate(name: "test", maxConcurrent: 1, perMinute: 10)
        let request = URLRequest(url: URL(string: "https://example.invalid/x")!)
        for _ in 0..<4 { _ = try? await gate.data(for: request, transport: transport) }
        let paused = await gate.isPaused
        XCTAssertFalse(paused)
        XCTAssertEqual(transport.calls, 4)
    }

    // MARK: When to ask again

    func testDetailsRefreshOnlyWhileTheyCanChange() {
        let now = kickoff.addingTimeInterval(3600)
        let live = fixture(state: .live)
        XCTAssertFalse(SportsInsights.detailsNeedRefresh(fetchedAt: now.addingTimeInterval(-30), stateAtFetch: .live, fixture: live, now: now))
        XCTAssertTrue(SportsInsights.detailsNeedRefresh(fetchedAt: now.addingTimeInterval(-60), stateAtFetch: .live, fixture: live, now: now),
                      "live: once a minute")
        let done = fixture(state: .finished)
        XCTAssertTrue(SportsInsights.detailsNeedRefresh(fetchedAt: now.addingTimeInterval(-600), stateAtFetch: .live, fixture: done, now: now),
                      "once more after the final whistle")
        XCTAssertFalse(SportsInsights.detailsNeedRefresh(fetchedAt: now.addingTimeInterval(-86_400 * 30), stateAtFetch: .finished,
                                                         fixture: done, now: now), "then never")
        let later = SportsFixture(id: "x", league: .nba, kickoff: now.addingTimeInterval(3 * 3600), home: team("1", "A"),
                                  away: team("2", "B"), state: .scheduled)
        XCTAssertFalse(SportsInsights.detailsNeedRefresh(fetchedAt: now.addingTimeInterval(-3600), stateAtFetch: .scheduled,
                                                         fixture: later, now: now), "form doesn't change before kick-off")
    }

    func testTablesRefreshWhenAGameFinishes() {
        let now = kickoff
        let fetched = now.addingTimeInterval(-3600)
        XCTAssertFalse(SportsInsights.needsRefresh(fetchedAt: fetched, fromFallback: false, settledAtFetch: ["a"], settledNow: ["a"],
                                                   maxAge: 6 * 3600, now: now))
        XCTAssertTrue(SportsInsights.needsRefresh(fetchedAt: fetched, fromFallback: false, settledAtFetch: ["a"], settledNow: ["a", "b"],
                                                  maxAge: 6 * 3600, now: now), "a game finished since")
        XCTAssertTrue(SportsInsights.needsRefresh(fetchedAt: now.addingTimeInterval(-7 * 3600), fromFallback: false, settledAtFetch: [],
                                                  settledNow: [], maxAge: 6 * 3600, now: now))
        XCTAssertTrue(SportsInsights.needsRefresh(fetchedAt: now.addingTimeInterval(-31 * 60), fromFallback: true, settledAtFetch: [],
                                                  settledNow: [], maxAge: 6 * 3600, now: now), "a fallback table gives ESPN another go")
        XCTAssertFalse(SportsInsights.needsRefresh(fetchedAt: now.addingTimeInterval(-30), fromFallback: false, settledAtFetch: [],
                                                   settledNow: ["new"], maxAge: 6 * 3600, now: now), "never twice a minute")
    }

    // MARK: Scoreboard window

    func testFeedWindowCoversTheViewersWholeYesterday() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T00:30:00Z")!
        let days = SportsCenter.days(around: now)
        XCTAssertEqual(days.count, 9)
        // 00:30 UK on Saturday is Friday evening in New York; a game that
        // kicked off 19:30 New York on Thursday was "yesterday" in the UK.
        XCTAssertEqual(days.first, "20261209")
        XCTAssertTrue(days.contains("20261210"))
    }

    func testTodayIsFetchedFirstThenTheDaysEitherSide() {
        XCTAssertEqual(SportsCenter.priority(day: "20261212", today: "20261212"), 0)
        XCTAssertEqual(SportsCenter.priority(day: "20261211", today: "20261212"), 1)
        XCTAssertEqual(SportsCenter.priority(day: "20261213", today: "20261212"), 2)
        XCTAssertEqual(SportsCenter.priority(day: "20261218", today: "20261212"), 12)
        XCTAssertEqual(SportsCenter.priority(day: "20270101", today: "20261231"), 2, "across a year")
    }

    func testAnEmptyDayAheadIsAskedForOnceADay() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T16:00:00Z")!
        XCTAssertFalse(SportsCenter.isStale(([], now.addingTimeInterval(-12 * 3600)), day: "20261215", now: now))
        XCTAssertTrue(SportsCenter.isStale(([], now.addingTimeInterval(-25 * 3600)), day: "20261215", now: now))
    }

    // MARK: Lenient decoding

    func testFlexStringsAndLossyArrays() throws {
        struct Box: Decodable { var values: SportsLossyArray<SportsFlexString> }
        let box = try JSONDecoder().decode(Box.self, from: Data(#"{"values":["2",3,1.5,{"displayValue":"+10"},{"value":7},true]}"#.utf8))
        XCTAssertEqual(box.values.elements.map(\.value), ["2", "3", "1.5", "+10", "7", "true"])
        struct Strict: Decodable { var n: Int }
        struct Holder: Decodable { var items: SportsLossyArray<Strict> }
        let holder = try JSONDecoder().decode(Holder.self, from: Data(#"{"items":[{"n":1},{"n":"x"},"y",{"n":3}]}"#.utf8))
        XCTAssertEqual(holder.items.elements.map(\.n), [1, 3])
    }

    // MARK: The viewer's own key

    func testAKeyIsCheckedBeforeItIsUsed() async {
        let refused = FakeSportsTransport(status: 400, body: #"{"Message":"Invalid Premium API key"}"#)
        let refusedResult = await SportsDBClient.check(key: "nope", transport: refused)
        XCTAssertEqual(refusedResult, .invalid)
        let accepted = FakeSportsTransport(status: 200, body: #"{"leagues":[{"idLeague":"4328"}]}"#)
        let acceptedResult = await SportsDBClient.check(key: "good", transport: accepted)
        XCTAssertEqual(acceptedResult, .valid)
        XCTAssertEqual(accepted.lastURL?.path, "/api/v1/json/good/lookupleague.php")
        let down = FakeSportsTransport(status: 503)
        let downResult = await SportsDBClient.check(key: "maybe", transport: down)
        XCTAssertEqual(downResult, .unknown, "no answer: saved, not refused")
        await SportsRequestGate.sportsDBPremium.resume()
    }

    func testKeysAreMaskedInSettings() {
        XCTAssertEqual(SportsDBClient.masked("abcd1234"), "••••1234")
        XCTAssertEqual(SportsDBClient.masked("123"), "•••")
    }

    // MARK: Audio tracks panel

    func testAudioPanelIsAsTallAsItsTracks() {
        XCTAssertEqual(LivePlayerAudioLayout.listHeight(rows: 1), 64)
        XCTAssertEqual(LivePlayerAudioLayout.listHeight(rows: 2), 134)
        XCTAssertEqual(LivePlayerAudioLayout.listHeight(rows: 7), 7 * 64 + 6 * 6)
        XCTAssertEqual(LivePlayerAudioLayout.listHeight(rows: 12), 7 * 64 + 6 * 6 + 6 + 32,
                       "past seven it scrolls, half a row showing")
    }
}

private final class FakeSportsTransport: LiveTVTransport, @unchecked Sendable {
    var status: Int
    var body: String
    private(set) var calls = 0
    private(set) var lastURL: URL?

    init(status: Int, body: String = "{}") {
        self.status = status
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        calls += 1
        lastURL = request.url
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        throw URLError(.unsupportedURL)
    }
}
#endif
