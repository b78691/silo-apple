#if os(tvOS)
import XCTest
@testable import Silo

/// The UFC in the Sports hub (one fixture per card, named by its main
/// event) and hiding leagues the viewer doesn't follow.
final class SportsUFCAndLeaguesTests: XCTestCase {
    private let iso = ISO8601DateFormatter()

    /// The shape of ESPN's mma/ufc scoreboard: one event per card, one
    /// competition per bout, prelims first and the main event last.
    private func card(mainState: String, mainName: String, winner: Int? = nil, segments: Bool = true) -> String {
        func bout(_ id: Int, _ date: String, _ a: String, _ b: String, state: String, name: String,
                  segment: String, winner: Int? = nil, extra: String = "") -> String {
            let seg = segments ? #","cardSegment":{"name":"\#(segment)"}"# : ""
            return """
            {"id":"\(id)","date":"\(date)"\(seg)\(extra),
             "status":{"type":{"name":"\(name)","state":"\(state)"}\(state == "post" ? #","period":2,"result":{"displayName":"KO/TKO","shortDisplayName":"KO/TKO"}"# : "")},
             "competitors":[
               {"id":"1\(id)","order":1,"winner":\(winner == 0 ? "true" : "false"),"athlete":{"displayName":"\(a)","shortName":"\(a.prefix(1)). \(a.split(separator: " ").dropFirst().joined(separator: " "))","flag":{"href":"https://flags/\(id)a.png"}}},
               {"id":"2\(id)","order":2,"winner":\(winner == 1 ? "true" : "false"),"athlete":{"displayName":"\(b)","shortName":"\(b.prefix(1)). \(b.split(separator: " ").dropFirst().joined(separator: " "))"}}]}
            """
        }
        let bouts = [
            bout(1, "2026-12-06T23:00Z", "Early One", "Early Two", state: "post", name: "STATUS_FINAL", segment: "early prelims", winner: 0),
            bout(2, "2026-12-07T01:00Z", "Prelim One", "Prelim Two", state: "post", name: "STATUS_FINAL", segment: "prelims", winner: 1),
            bout(3, "2026-12-07T03:00Z", "Co Main", "Co Other", state: mainState, name: mainName, segment: "main", winner: winner),
            bout(4, "2026-12-07T04:00Z", "Alexandre Pantoja", "Kai Asakura", state: mainState, name: mainName, segment: "main",
                 winner: winner, extra: #","type":{"abbreviation":"Flyweight - Title Fight"}"#),
        ]
        return """
        {"events":[{"id":"600041234","date":"2026-12-06T23:00Z","name":"UFC 310: Pantoja vs. Asakura","shortName":"UFC 310",
          "competitions":[\(bouts.joined(separator: ","))]}]}
        """
    }

    func testACardIsOneFixtureNamedByItsMainEvent() throws {
        let fixtures = try SportsScoreboardClient.parse(Data(card(mainState: "pre", mainName: "STATUS_SCHEDULED").utf8), league: .ufc)
        XCTAssertEqual(fixtures.count, 1)
        let fight = try XCTUnwrap(fixtures.first)
        XCTAssertEqual(fight.id, "ufc:600041234")
        XCTAssertEqual(fight.fight?.event, "UFC 310")
        XCTAssertEqual(fight.fight?.weightClass, "Flyweight")
        XCTAssertEqual(fight.fight?.bouts, 4)
        XCTAssertEqual(fight.home.shortName, "Pantoja")
        XCTAssertEqual(fight.away.shortName, "Asakura")
        XCTAssertEqual(fight.home.id, "fighter:14", "a fighter is never taken for a club")
        XCTAssertEqual(fight.home.logoURL, "https://flags/4a.png")
        XCTAssertEqual(fight.title, "UFC 310: Pantoja v Asakura")
        XCTAssertEqual(fight.kickoff, iso.date(from: "2026-12-07T03:00:00Z"), "starts when the main card does")
        XCTAssertEqual(fight.state, .live, "prelims done, main card to come: the card is on")
        XCTAssertEqual(fight.statusText, "Fight 3 of 4")
        XCTAssertFalse(fight.hasTeams)
        XCTAssertNil(fight.homeScore)
        XCTAssertEqual(fight.lines(hideScores: false).map(\.trailing), [nil, nil], "no 0–0 before the main event")
    }

    func testWithoutCardSegmentsTheMainCardIsTheLastFiveBouts() throws {
        let fixtures = try SportsScoreboardClient.parse(
            Data(card(mainState: "pre", mainName: "STATUS_SCHEDULED", segments: false).utf8), league: .ufc)
        XCTAssertEqual(fixtures.first?.kickoff, iso.date(from: "2026-12-06T23:00:00Z"), "four bouts: all of them")
    }

    func testTheMainEventsWinnerIsTheResult() throws {
        let fixtures = try SportsScoreboardClient.parse(
            Data(card(mainState: "post", mainName: "STATUS_FINAL", winner: 1).utf8), league: .ufc)
        let fight = try XCTUnwrap(fixtures.first)
        XCTAssertEqual(fight.state, .finished)
        XCTAssertEqual(fight.homeScore, "L")
        XCTAssertEqual(fight.awayScore, "W")
        XCTAssertEqual(fight.fight?.method, "KO/TKO · R2")
        XCTAssertEqual(fight.lines(hideScores: false).map(\.trailing), ["L", "W"])
        XCTAssertEqual(fight.lines(hideScores: true).map(\.trailing), [nil, nil], "Hide scores hides the result")
        XCTAssertNil(SportsFormat.score(fight, hidden: true))
    }

    func testFighterSurnames() {
        XCTAssertEqual(SportsFight.surname(shortName: "A. Pantoja", displayName: "Alexandre Pantoja"), "Pantoja")
        XCTAssertEqual(SportsFight.surname(shortName: nil, displayName: "Khalil Rountree Jr."), "Rountree")
        XCTAssertEqual(SportsFight.surname(shortName: "K. Rountree Jr.", displayName: "Khalil Rountree Jr."), "Rountree")
        XCTAssertEqual(SportsFight.surname(shortName: nil, displayName: "Shogun"), "Shogun")
        XCTAssertEqual(SportsFight.eventName("UFC Fight Night: Covington vs. Buckley"), "UFC Fight Night")
    }

    func testAFightCardIsFoundInGuideListings() throws {
        let fight = try XCTUnwrap(SportsScoreboardClient.parse(
            Data(card(mainState: "pre", mainName: "STATUS_SCHEDULED").utf8), league: .ufc).first)
        let prepared = SportsMatcher.prepare(fight)
        func listing(_ title: String, at offset: TimeInterval) -> LiveTVProgramme {
            LiveTVProgramme(channelKey: "k", start: fight.kickoff.addingTimeInterval(offset),
                            stop: fight.kickoff.addingTimeInterval(offset + 3 * 3600), title: title)
        }
        func strength(_ p: LiveTVProgramme) -> SportsBroadcast.Strength? {
            SportsMatcher.strength(of: p, text: SportsMatcher.text(of: p), for: prepared)
        }
        XCTAssertEqual(strength(listing("UFC 310: Pantoja vs Asakura", at: 0)), .certain)
        XCTAssertEqual(strength(listing("UFC 310 - Main Card", at: 0)), .likely)
        XCTAssertNil(strength(listing("UFC 310: Pantoja vs Asakura", at: 8 * 3600)), "a replay later isn't it")
    }

    func testUFCHasNoTableAndNoTeams() {
        XCTAssertFalse(SportsLeague.ufc.hasTable)
        XCTAssertFalse(SportsLeague.ufc.hasTeams)
        XCTAssertFalse(SportsLeague.formula1.hasTeams)
        XCTAssertTrue(SportsLeague.formula1.hasTable)
        XCTAssertTrue(SportsLeague.nba.hasTeams)
        XCTAssertNil(SportsDBClient.leagueID(.ufc))
    }

    // MARK: Hidden leagues

    private func settings() -> LiveTVSettings {
        LiveTVSettings(defaults: UserDefaults(suiteName: "leagues.\(UUID().uuidString)")!)
    }

    func testHiddenLeaguesAreKept() {
        let s = settings()
        XCTAssertEqual(s.sportsHiddenLeagues, SportsLeague.offByDefault, "the added leagues start off")
        s.sportsHiddenLeagues = [.nfl, .ufc]
        XCTAssertEqual(s.sportsHiddenLeagues, [.nfl, .ufc])
        s.sportsHiddenLeagues = []
        XCTAssertNil(s.defaults.object(forKey: "livetv.sportsHiddenLeagues"), "nothing hidden: nothing stored")
    }

    /// A league turned on stays on; turned off again, it's off.
    func testALeagueOffByDefaultCanBeTurnedOnAndOff() {
        let s = settings()
        XCTAssertTrue(s.sportsHiddenLeagues.contains(.mlb))
        s.sportsHiddenLeagues = s.sportsHiddenLeagues.subtracting([.mlb])
        XCTAssertFalse(s.sportsHiddenLeagues.contains(.mlb))
        XCTAssertTrue(s.sportsHiddenLeagues.contains(.wnba), "the others stay off")
        s.sportsHiddenLeagues.insert(.mlb)
        XCTAssertTrue(s.sportsHiddenLeagues.contains(.mlb))
    }

    /// Every league appears once in the Leagues screen, under its sport:
    /// College Basketball (after the NFL and NHL in the list) used to make a
    /// second "Basketball" section that wasn't drawn.
    func testEveryLeagueIsListedOnceUnderItsSport() {
        let sports = SportsLeaguePicker.grouped(SportsLeague.allCases)
        XCTAssertEqual(Set(sports.map(\.name)).count, sports.count, "one section per sport")
        XCTAssertEqual(sports.flatMap(\.leagues).count, SportsLeague.allCases.count)
        let basketball = sports.first { $0.leagues.contains(.nba) }
        XCTAssertEqual(basketball?.leagues, [.nba, .wnba, .collegeBasketball])
        XCTAssertEqual(SportsLeaguePicker.grouped([.nba, .nfl, .nhl, .collegeBasketball]).count, 3)
    }

    /// The added leagues: their ESPN paths, and how their games read.
    func testAddedLeagues() {
        XCTAssertEqual(SportsLeague.mlb.espnPath, "baseball/mlb")
        XCTAssertEqual(SportsLeague.collegeFootball.espnPath, "football/college-football")
        XCTAssertTrue(SportsLeague.mls.isFootball)
        XCTAssertFalse(SportsLeague.mls.isNorthAmerican, "MLS reads home first, like football")
        XCTAssertTrue(SportsLeague.collegeFootball.isCollege)
        XCTAssertFalse(SportsLeague.collegeFootball.nicknamesAreUnique)
        XCTAssertTrue(SportsLeague.wnba.nicknamesAreUnique)
        XCTAssertEqual(SportsInsightClient.periodLabel(7, league: .mlb), "Inn 7")
        XCTAssertFalse(SportsLeague.collegeBasketball.guideKeywords.contains("ncaa"), "college football shares the word")
    }

    #if DEBUG
    @MainActor
    func testHiddenLeaguesLeaveTheHub() {
        let s = settings()
        s.sportsHiddenLeagues = [.nba]
        let center = SportsCenter(settings: s)
        let kickoff = Date()
        func team(_ name: String) -> SportsTeam { SportsTeam(id: name, name: name, shortName: name, abbreviation: "AAA") }
        let games = [
            SportsFixture(id: "premierLeague:1", league: .premierLeague, kickoff: kickoff, home: team("A"), away: team("B"), state: .scheduled),
            SportsFixture(id: "nba:2", league: .nba, kickoff: kickoff, home: team("C"), away: team("D"), state: .scheduled),
        ]
        center.installDemo(fixtures: games, broadcasts: [:], country: .uk)
        XCTAssertEqual(center.fixtures.map(\.id), ["premierLeague:1"])
        XCTAssertFalse(center.shownLeagues.contains(.nba))

        center.hiddenLeagues = [.premierLeague]
        XCTAssertEqual(center.fixtures.map(\.id), ["nba:2"], "shown again at once, from what was loaded")
        XCTAssertEqual(s.sportsHiddenLeagues, [.premierLeague])
    }
    #endif
}
#endif
