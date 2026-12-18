#if os(tvOS)
import XCTest
@testable import Silo

/// Sports hub: ESPN parsing, finding games in guide listings, a channel's
/// country, and folding a provider's copies of one channel together.
final class SportsHubTests: XCTestCase {
    private let kickoff = Date(timeIntervalSince1970: 1_797_000_000) // a fixed instant

    private func team(_ name: String, short: String? = nil, abbr: String = "AAA") -> SportsTeam {
        SportsTeam(id: name, name: name, shortName: short ?? name, abbreviation: abbr)
    }

    private func fixture(_ home: SportsTeam, _ away: SportsTeam, league: SportsLeague = .premierLeague) -> SportsFixture {
        SportsFixture(id: "\(league.rawValue):1", league: league, kickoff: kickoff, home: home, away: away, state: .scheduled)
    }

    private func programme(_ title: String, startOffset: TimeInterval = 0, minutes: Double = 120,
                           key: String = "k1", description: String? = nil) -> LiveTVProgramme {
        let start = kickoff.addingTimeInterval(startOffset)
        return LiveTVProgramme(channelKey: key, start: start, stop: start.addingTimeInterval(minutes * 60), title: title,
                               description: description)
    }

    private func channel(_ name: String, id: Int, key: String = "k1") -> LiveTVChannel {
        LiveTVChannel(accountID: "a", streamID: id, number: id, name: name, epgChannelID: key, hasArchive: false,
                      archiveDays: 0, isAdult: false)
    }

    // MARK: ESPN

    func testParsesScheduledLiveAndFinishedGames() throws {
        let json = """
        {"events":[
          {"id":"1","date":"2026-12-12T15:00Z","competitions":[{"venue":{"fullName":"Craven Cottage"},
            "status":{"type":{"name":"STATUS_SCHEDULED","state":"pre","completed":false,"shortDetail":"Scheduled"}},
            "competitors":[
              {"homeAway":"home","score":"0","team":{"id":"370","displayName":"Fulham","shortDisplayName":"Fulham","abbreviation":"FUL","color":"ffffff","logo":"https://a.espncdn.com/i/teamlogos/soccer/500/370.png"}},
              {"homeAway":"away","score":"0","team":{"id":"337","displayName":"Brentford","shortDisplayName":"Brentford","abbreviation":"BRE","color":"f42727"}}]}]},
          {"id":"2","date":"2026-12-12T12:30:00Z","competitions":[{
            "status":{"type":{"name":"STATUS_SECOND_HALF","state":"in","completed":false,"shortDetail":"67'"}},
            "competitors":[
              {"homeAway":"home","score":"2","team":{"displayName":"Arsenal","abbreviation":"ARS"}},
              {"homeAway":"away","score":"1","team":{"displayName":"Chelsea","abbreviation":"CHE"}}]}]},
          {"id":"3","date":"2026-12-06T14:00Z","competitions":[{
            "status":{"type":{"name":"STATUS_FULL_TIME","state":"post","completed":true,"shortDetail":"FT"}},
            "competitors":[
              {"homeAway":"home","score":"2","team":{"displayName":"Everton","abbreviation":"EVE"}},
              {"homeAway":"away","score":"0","team":{"displayName":"Leeds United","abbreviation":"LEE"}}]}]},
          {"id":"4","date":"not a date","competitions":[]}
        ]}
        """
        let fixtures = try SportsScoreboardClient.parse(Data(json.utf8), league: .premierLeague)
        XCTAssertEqual(fixtures.count, 3, "an event it can't read is skipped, not fatal")

        let scheduled = fixtures[0]
        XCTAssertEqual(scheduled.id, "premierLeague:1")
        XCTAssertEqual(scheduled.state, .scheduled)
        XCTAssertNil(scheduled.homeScore, "no score before kick-off")
        XCTAssertEqual(scheduled.home.name, "Fulham")
        XCTAssertEqual(scheduled.away.abbreviation, "BRE")
        XCTAssertEqual(scheduled.venue, "Craven Cottage")
        XCTAssertEqual(scheduled.kickoff, ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z"))

        let live = fixtures[1]
        XCTAssertTrue(live.isLive)
        XCTAssertEqual(live.statusText, "67'")
        XCTAssertEqual(live.homeScore, "2")
        XCTAssertEqual(live.awayScore, "1")

        XCTAssertEqual(fixtures[2].state, .finished)
        XCTAssertEqual(fixtures[2].statusText, "FT")
    }

    func testFeedDayIsUSEastern() {
        // 01:30 UK on a Monday is Sunday evening in New York: ESPN files it under Sunday.
        let date = ISO8601DateFormatter().date(from: "2026-12-14T01:30:00Z")!
        XCTAssertEqual(SportsScoreboardClient.dayString(date), "20261213")
        let url = SportsScoreboardClient().url(league: .laLiga, day: "20261213")
        XCTAssertEqual(url.path, "/apis/site/v2/sports/soccer/esp.1/scoreboard")
        XCTAssertTrue(url.query?.contains("dates=20261213") == true)
    }

    // MARK: Formula 1

    func testFormula1WeekendBecomesOneFixturePerSession() throws {
        // The shape of ESPN's racing/f1 scoreboard (checked 2026-12-10).
        let json = """
        {"events":[{"id":"600057451","date":"2026-12-04T09:30Z","shortName":"Etihad Airways Abu Dhabi GP",
          "circuit":{"fullName":"Yas Marina Circuit","address":{"city":"Abu Dhabi"}},
          "competitions":[
            {"id":"401839146","date":"2026-12-05T14:00Z","type":{"abbreviation":"Qual"},
             "status":{"type":{"name":"STATUS_FINAL","state":"post","completed":true,"shortDetail":"Final"}},
             "competitors":[{"order":2,"athlete":{"displayName":"Kimi Antonelli","shortName":"K. Antonelli"}},
                            {"order":1,"athlete":{"displayName":"Isack Hadjar","shortName":"I. Hadjar"}}]},
            {"id":"401839147","date":"2026-12-06T13:00Z","type":{"abbreviation":"Race"},
             "status":{"type":{"name":"STATUS_SCHEDULED","state":"pre","completed":false}},
             "competitors":[]}]}]}
        """
        let sessions = try SportsScoreboardClient.parse(Data(json.utf8), league: .formula1)
        XCTAssertEqual(sessions.count, 2)
        let qualifying = sessions[0]
        XCTAssertEqual(qualifying.id, "formula1:401839146")
        XCTAssertEqual(qualifying.kickoff, ISO8601DateFormatter().date(from: "2026-12-05T14:00:00Z"))
        XCTAssertEqual(qualifying.state, .finished)
        XCTAssertEqual(qualifying.race?.grandPrix, "Abu Dhabi GP", "the title sponsor is dropped")
        XCTAssertEqual(qualifying.race?.sessionName, "Qualifying")
        XCTAssertEqual(qualifying.race?.leaders, ["I. Hadjar", "K. Antonelli"], "in finishing order")
        XCTAssertEqual(qualifying.venue, "Yas Marina Circuit")
        XCTAssertEqual(qualifying.title, "Abu Dhabi GP · Qualifying")
        XCTAssertEqual(sessions[1].race?.leaders, [], "no order before it starts")

        let lines = qualifying.lines(hideScores: false)
        XCTAssertEqual(lines.map(\.text), ["Abu Dhabi GP", "Qualifying"])
        XCTAssertEqual(lines[1].trailing, "P1 I. Hadjar")
        XCTAssertNil(qualifying.lines(hideScores: true)[1].trailing, "Hide scores hides the result too")
    }

    func testGrandPrixNamesLoseTheirSponsor() {
        XCTAssertEqual(SportsRace.grandPrixName("Qatar Airways Australian GP"), "Australian GP")
        XCTAssertEqual(SportsRace.grandPrixName("Heineken Chinese GP"), "Chinese GP")
        XCTAssertEqual(SportsRace.grandPrixName("Monaco GP"), "Monaco GP")
        XCTAssertEqual(SportsRace.grandPrixName("Qatar GP"), "Qatar GP")
        XCTAssertEqual(SportsRace.grandPrixName("Some New GP"), "Some New GP", "an unknown race keeps ESPN's name")
    }

    func testFormula1MatchesGuideListingsByPlaceAndSession() {
        let start = ISO8601DateFormatter().date(from: "2026-06-07T13:00:00Z")!
        let team = SportsRace.team(grandPrix: "Monaco GP", city: "Monte Carlo")
        let race = SportsFixture(id: "formula1:1", league: .formula1, kickoff: start, home: team, away: team,
                                 state: .scheduled, race: SportsRace(grandPrix: "Monaco GP", session: "Race"))
        let prepared = SportsMatcher.prepare(race)
        func listing(_ title: String, at offset: TimeInterval) -> LiveTVProgramme {
            LiveTVProgramme(channelKey: "k", start: start.addingTimeInterval(offset),
                            stop: start.addingTimeInterval(offset + 3 * 3600), title: title)
        }
        let live = listing("Formula 1: Monaco Grand Prix - Race", at: -30 * 60)
        XCTAssertEqual(SportsMatcher.strength(of: live, text: SportsMatcher.text(of: live), for: prepared), .certain)
        let qualifying = listing("Formula 1: Monaco Grand Prix - Qualifying", at: -30 * 60)
        XCTAssertNil(SportsMatcher.strength(of: qualifying, text: SportsMatcher.text(of: qualifying), for: prepared),
                     "another session on air at race time isn't the race")
    }

    func testFootballFirstThenNorthAmerica() {
        XCTAssertEqual(SportsLeague.allCases.map(\.espnPath), [
            "soccer/eng.1", "soccer/uefa.champions", "soccer/eng.2", "soccer/uefa.europa", "soccer/esp.1", "soccer/ita.1",
            "soccer/ger.1", "soccer/fra.1", "soccer/ned.1", "soccer/por.1", "soccer/sco.1", "soccer/usa.1",
            "racing/f1", "mma/ufc",
            "basketball/nba", "basketball/wnba", "basketball/mens-college-basketball",
            "football/nfl", "football/college-football", "hockey/nhl", "baseball/mlb",
        ])
        XCTAssertEqual(Array(SportsLeague.allCases.prefix(2)), [.premierLeague, .championsLeague])
        XCTAssertEqual(SportsLeague.allCases.filter(\.isNorthAmerican),
                       [.nba, .wnba, .collegeBasketball, .nfl, .collegeFootball, .nhl, .mlb])
    }

    func testNorthAmericanGamesReadAwayAtHome() {
        let bills = team("Buffalo Bills", short: "Bills")
        let chiefs = team("Kansas City Chiefs", short: "Chiefs")
        XCTAssertEqual(fixture(chiefs, bills, league: .nfl).title, "Bills @ Chiefs")
        XCTAssertEqual(fixture(chiefs, bills, league: .championsLeague).title, "Chiefs v Bills")
    }

    func testCollegeTeamsAreKnownBySchoolNotMascot() {
        var duke = team("Duke Blue Devils", short: "Duke")
        duke.location = "Duke"
        var spartans = team("Michigan State Spartans", short: "Michigan St")
        spartans.location = "Michigan State"
        let dukeNames = SportsTeamNames.variants(for: duke, league: .collegeBasketball)
        XCTAssertTrue(dukeNames.contains("duke"))
        XCTAssertFalse(dukeNames.contains("devils"), "college nicknames are shared")
        XCTAssertTrue(SportsTeamNames.variants(for: spartans, league: .collegeBasketball).contains("michigan state"))
        XCTAssertTrue(SportsTeamNames.variants(for: team("Toronto Maple Leafs", short: "Maple Leafs"), league: .nhl)
            .contains("maple leafs"))
    }

    // MARK: Names

    func testTeamNamesIncludeWhatGuidesWrite() {
        let united = SportsTeamNames.variants(for: team("Manchester United", short: "Man United"), league: .premierLeague)
        XCTAssertTrue(united.contains("man utd"))
        XCTAssertTrue(united.contains("manchester united"))
        let grizzlies = SportsTeamNames.variants(for: team("Memphis Grizzlies", short: "Grizzlies"), league: .nba)
        XCTAssertTrue(grizzlies.contains("grizzlies"))
        XCTAssertFalse(grizzlies.contains("memphis"), "a city alone is not a team")
        let psg = SportsTeamNames.variants(for: team("Paris Saint-Germain", short: "PSG"), league: .ligue1)
        XCTAssertTrue(psg.contains("psg"))
    }

    func testNormaliseFoldsAccentsAndPunctuation() {
        XCTAssertEqual(SportsText.normalise("Atlético de Madrid v. Bayern München!"), "atletico de madrid v bayern munchen")
        XCTAssertEqual(SportsText.normalise("Brighton & Hove Albion"), "brighton and hove albion")
        XCTAssertTrue(SportsText.contains("live inter milan v juventus", word: "inter"))
        XCTAssertFalse(SportsText.contains("internazionale news", word: "inter"))
    }

    // MARK: Matching

    func testBothTeamsOnAirAtKickoffIsCertain() {
        let p = SportsMatcher.prepare(fixture(team("Manchester United", short: "Man United"), team("Tottenham Hotspur", short: "Tottenham")))
        let listing = programme("Live Premier League: Man Utd v Spurs", startOffset: -30 * 60, minutes: 180)
        XCTAssertEqual(SportsMatcher.strength(of: listing, text: SportsMatcher.text(of: listing), for: p), .certain)
    }

    func testABuildUpThatRunsIntoTheGameCounts() {
        let p = SportsMatcher.prepare(fixture(team("Arsenal"), team("Chelsea")))
        let listing = programme("Super Sunday", startOffset: -90 * 60, minutes: 240,
                                description: "Arsenal v Chelsea. Coverage of the Premier League match.")
        XCTAssertEqual(SportsMatcher.strength(of: listing, text: SportsMatcher.text(of: listing), for: p), .certain)
    }

    func testReplaysAndEarlierShowsAreLeftOut() {
        let p = SportsMatcher.prepare(fixture(team("Arsenal"), team("Chelsea")))
        let replay = programme("Arsenal v Chelsea (replay)", startOffset: 6 * 3600)
        XCTAssertNil(SportsMatcher.strength(of: replay, text: SportsMatcher.text(of: replay), for: p))
        let preview = programme("Arsenal v Chelsea preview", startOffset: -2 * 3600, minutes: 60)
        XCTAssertNil(SportsMatcher.strength(of: preview, text: SportsMatcher.text(of: preview), for: p))
        let morning = programme("Arsenal v Chelsea", startOffset: -5 * 3600, minutes: 6 * 60)
        XCTAssertNil(SportsMatcher.strength(of: morning, text: SportsMatcher.text(of: morning), for: p),
                     "a block that began hours before is a different show")
    }

    func testOneTeamNeedsTheCompetitionAndAStartAtKickoff() {
        let p = SportsMatcher.prepare(fixture(team("Arsenal"), team("Chelsea")))
        let named = programme("Premier League Live: Arsenal", startOffset: -10 * 60)
        XCTAssertEqual(SportsMatcher.strength(of: named, text: SportsMatcher.text(of: named), for: p), .likely)
        let bare = programme("Arsenal Women", startOffset: 0)
        XCTAssertNil(SportsMatcher.strength(of: bare, text: SportsMatcher.text(of: bare), for: p))
    }

    func testBroadcastsKeepEachChannelOnceAtItsStrongest() {
        let f = fixture(team("Arsenal"), team("Chelsea"))
        let channels = [channel("UK: Sky Sports Main Event FHD", id: 1), channel("UK: Sky Sports Main Event HD", id: 2)]
        let listings = ["k1": [programme("Live Premier League: Arsenal v Chelsea", startOffset: -15 * 60, minutes: 150),
                               programme("Premier League Live: Arsenal", startOffset: 0, minutes: 60)]]
        let found = SportsMatcher.broadcasts(fixtures: [f], channels: channels, listings: listings) { _ in .uk }
        XCTAssertEqual(found[f.id]?.count, 2, "both channels on that guide key, each once")
        XCTAssertTrue(found[f.id]?.allSatisfy { $0.strength == .certain } == true)
    }

    // MARK: Countries

    func testCountryFromProviderLabels() {
        XCTAssertEqual(SportsCountryDetector.country(channelName: "UK: Sky Sports Main Event", categoryName: nil), .uk)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "|ES| DAZN LaLiga", categoryName: nil), .es)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "DAZN 1", categoryName: "ES | DEPORTES"), .es)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "Premier 1", categoryName: "UK | SPORTS"), .uk)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "Canal+ Foot", categoryName: "France Sport"), .fr)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "Sky Sports Main Event", categoryName: nil), .uk,
                       "a broadcaster only one country has")
        XCTAssertEqual(SportsCountryDetector.country(channelName: "Sky Sport Bundesliga 1", categoryName: nil), .de)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "beIN Sports 1 Arabic", categoryName: nil), .mena)
        XCTAssertEqual(SportsCountryDetector.country(channelName: "NBA TV", categoryName: nil), .us)
        XCTAssertNil(SportsCountryDetector.country(channelName: "DAZN 1", categoryName: "SPORTS"),
                     "nothing to go on: listed under Other, not guessed")
    }

    func testSuggestedCountryFollowsTheRegion() {
        XCTAssertEqual(SportsCountry.suggested(regionCode: "GB"), .uk)
        XCTAssertEqual(SportsCountry.suggested(regionCode: "US"), .us)
        XCTAssertEqual(SportsCountry.suggested(regionCode: "AE"), .mena)
    }

    // MARK: Channel rows

    func testCopiesOfOneChannelAreOneRow() {
        let base = programme("Arsenal v Chelsea")
        let list = ["UK: Sky Sports Main Event SD", "UK: Sky Sports Main Event FHD", "UK: Sky Sports Main Event HD"]
            .enumerated().map { i, name in
                SportsBroadcast(channel: channel(name, id: 10 + i), programme: base, country: .uk, strength: .certain)
            }
        let groups = SportsChannelGroup.make(list)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "Sky Sports Main Event")
        XCTAssertEqual(groups[0].broadcasts.count, 3)
        XCTAssertNotEqual(LiveTVChannelStyle.qualityBadge(groups[0].primary.channel.name), "SD", "an HD copy plays first")
    }

    func testViewersCountryComesFirst() {
        let base = programme("Arsenal v Chelsea")
        let list = [
            SportsBroadcast(channel: channel("US: USA Network", id: 1), programme: base, country: .us, strength: .certain),
            SportsBroadcast(channel: channel("US: Peacock", id: 2), programme: base, country: .us, strength: .certain),
            SportsBroadcast(channel: channel("UK: Sky Sports Premier League", id: 3), programme: base, country: .uk, strength: .certain),
            SportsBroadcast(channel: channel("Mystery Sports 1", id: 4), programme: base, country: nil, strength: .certain),
        ]
        let ordered = SportsChannelGroup.ordered(SportsChannelGroup.make(list), first: .uk)
        XCTAssertEqual(ordered.map { $0.0 }, [.uk, .us, nil], "yours, then others by size, unknown last")
    }

    // MARK: Refresh policy

    func testCachedDaysAreAskedForAgainOnlyWhenStale() {
        let now = ISO8601DateFormatter().date(from: "2026-12-12T16:00:00Z")!
        let today = SportsScoreboardClient.dayString(now)
        let calm = SportsFixture(id: "x", league: .nba, kickoff: now.addingTimeInterval(6 * 3600),
                                 home: team("A"), away: team("B"), state: .scheduled)
        var live = calm
        live.state = .live
        XCTAssertTrue(SportsCenter.isStale(nil, day: today, now: now))
        XCTAssertFalse(SportsCenter.isStale(([calm], now.addingTimeInterval(-5 * 60)), day: today, now: now))
        XCTAssertTrue(SportsCenter.isStale(([live], now.addingTimeInterval(-90)), day: today, now: now),
                      "a game on: once a minute")
        var done = calm
        done.state = .finished
        XCTAssertFalse(SportsCenter.isStale(([done], now.addingTimeInterval(-86_400)), day: "20261201", now: now),
                       "a finished day is never asked for again")
        XCTAssertFalse(SportsCenter.isStale(([calm], now.addingTimeInterval(-3600)), day: "20261215", now: now))
    }

    func testOnlySportsChannelsAreRead() {
        XCTAssertTrue(SportsCenter.looksLikeSports(name: "UK: Sky Sports Main Event", group: nil))
        XCTAssertTrue(SportsCenter.looksLikeSports(name: "DAZN 1", group: "ES"))
        XCTAssertTrue(SportsCenter.looksLikeSports(name: "Channel 5", group: "UK | SPORTS"))
        XCTAssertFalse(SportsCenter.looksLikeSports(name: "BBC One", group: "UK | ENTERTAINMENT"))
    }
}
#endif
