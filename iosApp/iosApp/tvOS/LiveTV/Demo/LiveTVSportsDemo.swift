#if os(tvOS) && DEBUG
import SwiftUI

/// Demo states 11–18 (screenshots): the Sports hub (with My Teams), Where
/// to watch, the country picker, the Match Centre, Form & H2H and Table
/// tabs, the league table and a team page, on fixed games and channels,
/// with no request to ESPN or to a provider. Kick-offs are set around the launch time so the hub has
/// games live now, later today and in the days after.
struct LiveTVDemoSports: View {
    let state: String
    @State private var ready = false

    var body: some View {
        Group {
            if !ready {
                LiveTVTokens.backgroundGradient
            } else if state == "13" {
                SportsCountryPicker(initial: .uk) { _ in }
            } else if let tab = Self.matchTab(state) {
                SportsMatchView(fixtureID: LiveTVSportsDemoData.heroID, onWatch: { _, _ in },
                                onMultiview: { _ in }, onClose: {}, initialTab: tab)
            } else if state == "17" {
                SportsTableScreen(initialLeague: .premierLeague, onWatch: { _, _ in }, onMultiview: { _ in }, onClose: {})
            } else if state == "18", let arsenal = SportsCenter.shared.fixture(id: LiveTVSportsDemoData.heroID)?.home {
                SportsTeamView(team: SportsFavourite(league: .premierLeague, team: arsenal),
                               onWatch: { _, _ in }, onMultiview: { _ in }, onClose: {})
            } else {
                SportsHubView(onClose: {}, onWatch: { _, _ in }, onMultiview: { _ in })
            }
        }
        .ignoresSafeArea()
        .task {
            let data = LiveTVSportsDemoData(now: Date())
            SportsCenter.shared.installDemo(fixtures: data.fixtures, broadcasts: data.broadcasts, country: .uk)
            let arsenal = data.fixtures[0].home
            let favourite = SportsFavourite(league: .premierLeague, team: arsenal)
            SportsInsights.shared.installDemo(details: [LiveTVSportsDemoData.heroID: data.heroDetails], tables: [data.premierLeagueTable],
                                              schedules: [favourite.id: data.arsenalSchedule])
            // My Teams: Arsenal (live in the hero) and the Celtics.
            SportsCenter.shared.favourites = [favourite, SportsFavourite(league: .nba, team: data.fixtures[2].home)]
            ready = true
        }
    }

    /// 12 Where to watch, 14 Match Centre, 15 Form & H2H, 16 Table.
    static func matchTab(_ state: String) -> SportsMatchTab? {
        switch state {
        case "12": return .watch
        case "14": return .centre
        case "15": return .form
        case "16": return .table
        default: return nil
        }
    }
}

struct LiveTVSportsDemoData {
    static let heroID = "premierLeague:demo-1"

    /// The hero game's Match Centre and Form & H2H.
    var heroDetails: SportsMatchDetails {
        let hero = fixtures[0]
        let home = hero.home.id, away = hero.away.id
        var details = SportsMatchDetails()
        details.plays = [
            SportsPlay(id: "6", kind: .substitution, clock: "67'", teamID: home, title: "Trossard on for Martinelli"),
            SportsPlay(id: "5", kind: .goal, clock: "61'", teamID: home, title: "Bukayo Saka", detail: "Assist: Martin Ødegaard", score: "2–1"),
            SportsPlay(id: "4", kind: .yellowCard, clock: "55'", teamID: away, title: "Moisés Caicedo", detail: "Yellow card"),
            SportsPlay(id: "3", kind: .goal, clock: "44'", teamID: away, title: "Cole Palmer (pen)", score: "1–1"),
            SportsPlay(id: "2", kind: .yellowCard, clock: "32'", teamID: home, title: "Declan Rice", detail: "Yellow card"),
            SportsPlay(id: "1", kind: .goal, clock: "12'", teamID: home, title: "Kai Havertz", detail: "Assist: Bukayo Saka", score: "1–0"),
        ]
        details.stats = [
            SportsStatLine(id: "possessionPct", label: "Possession", home: "58%", away: "42%", homeShare: 0.58),
            SportsStatLine(id: "totalShots", label: "Shots", home: "14", away: "9", homeShare: 14.0 / 23),
            SportsStatLine(id: "shotsOnTarget", label: "On target", home: "6", away: "3", homeShare: 6.0 / 9),
            SportsStatLine(id: "wonCorners", label: "Corners", home: "7", away: "2", homeShare: 7.0 / 9),
            SportsStatLine(id: "foulsCommitted", label: "Fouls", home: "8", away: "11", homeShare: 8.0 / 19),
            SportsStatLine(id: "passAccuracy", label: "Pass accuracy", home: "89%", away: "84%", homeShare: 89.0 / 173),
        ]
        details.leaders = [
            SportsLeader(teamID: home, category: "Total Shots", name: "B. Saka", value: "4"),
            SportsLeader(teamID: away, category: "Total Shots", name: "C. Palmer", value: "3"),
        ]
        func game(_ result: String, _ opponent: String, _ venue: String, _ score: String) -> SportsFormGame {
            SportsFormGame(result: result, opponent: opponent, opponentAbbreviation: opponent, venue: venue, score: score)
        }
        details.form = [
            SportsTeamForm(teamID: home, games: [game("W", "TOT", "v", "2-0"), game("L", "NEW", "@", "0-1"), game("W", "BAY", "@", "3-1"),
                                                 game("D", "MUN", "v", "1-1"), game("W", "FUL", "@", "2-0")]),
            SportsTeamForm(teamID: away, games: [game("W", "BHA", "v", "3-1"), game("D", "LIV", "@", "1-1"), game("W", "EVE", "v", "2-0"),
                                                 game("L", "MCI", "@", "1-2"), game("W", "WHU", "v", "2-1")]),
        ]
        let day: TimeInterval = 86_400
        details.meetings = [
            SportsMeeting(id: "m1", date: hero.kickoff.addingTimeInterval(-250 * day), home: hero.away, away: hero.home,
                          homeScore: "1", awayScore: "1", competition: "Premier League"),
            SportsMeeting(id: "m2", date: hero.kickoff.addingTimeInterval(-420 * day), home: hero.home, away: hero.away,
                          homeScore: "2", awayScore: "0", competition: "Premier League"),
            SportsMeeting(id: "m3", date: hero.kickoff.addingTimeInterval(-600 * day), home: hero.away, away: hero.home,
                          homeScore: "2", awayScore: "1", competition: "FA Cup"),
        ]
        return details
    }

    /// Arsenal's season around the hero game: fixtures to come and results.
    var arsenalSchedule: SportsTeamSchedule {
        let hero = fixtures[0]
        let arsenal = hero.home
        let others = Dictionary(fixtures.flatMap { [$0.home, $0.away] }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let day: TimeInterval = 86_400
        func game(_ id: String, _ opponent: String, home: Bool, at offset: TimeInterval, _ score: (String, String)? = nil,
                  competition: String? = nil) -> SportsFixture? {
            guard let other = others[opponent] else { return nil }
            return SportsFixture(id: "premierLeague:demo-arsenal-\(id)", league: .premierLeague,
                                 kickoff: hero.kickoff.addingTimeInterval(offset),
                                 home: home ? arsenal : other, away: home ? other : arsenal,
                                 state: score == nil ? .scheduled : .finished, statusText: score == nil ? nil : "FT",
                                 homeScore: score?.0, awayScore: score?.1, competition: competition)
        }
        let upcoming = [hero] + [game("1", "364", home: false, at: 7 * day),
                                 game("2", "132", home: true, at: 10 * day, competition: "UCL"),
                                 game("3", "382", home: true, at: 14 * day),
                                 game("4", "360", home: false, at: 21 * day)].compactMap { $0 }
        let results = [game("r1", "360", home: true, at: -7 * day, ("1", "1")),
                       game("r2", "132", home: false, at: -10 * day, ("1", "3"), competition: "UCL"),
                       game("r3", "382", home: false, at: -14 * day, ("1", "0")),
                       game("r4", "364", home: true, at: -21 * day, ("2", "0")),
                       game("r5", "363", home: false, at: -28 * day, ("1", "2"))].compactMap { $0 }
        return SportsTeamSchedule(upcoming: upcoming, results: results)
    }

    /// The top of the Premier League table, Arsenal and Chelsea in it.
    var premierLeagueTable: SportsTable {
        let (columns, emphasis) = SportsInsightClient.columns(.premierLeague)
        let teams = Dictionary(fixtures.flatMap { [$0.home, $0.away] }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rows: [(String, [String], String?, String?)] = [
            ("359", ["14", "9", "4", "1", "21", "11", "+10", "31"], "Champions League", "#81D6AC"),
            ("382", ["14", "9", "2", "3", "30", "16", "+14", "29"], "Champions League", "#81D6AC"),
            ("364", ["14", "8", "4", "2", "26", "15", "+11", "28"], "Champions League", "#81D6AC"),
            ("363", ["14", "7", "4", "3", "25", "16", "+9", "25"], "Champions League", "#81D6AC"),
            ("360", ["14", "6", "2", "6", "19", "20", "-1", "20"], "Europa League", "#B5E7CE"),
        ]
        let tableRows = rows.enumerated().compactMap { index, row -> SportsTable.Row? in
            guard let team = teams[row.0] else { return nil }
            return SportsTable.Row(rank: index + 1, team: team, values: row.1, note: row.2, noteColorHex: row.3)
        }
        return SportsTable(league: .premierLeague, columns: columns,
                           groups: [SportsTable.Group(name: "Premier League", rows: tableRows)], emphasis: emphasis)
    }

    let fixtures: [SportsFixture]
    let broadcasts: [String: [SportsBroadcast]]

    init(now: Date) {
        func team(_ id: String, _ name: String, _ short: String, _ abbr: String, _ location: String,
                  _ color: String, _ alt: String, _ logo: String) -> SportsTeam {
            SportsTeam(id: id, name: name, shortName: short, abbreviation: abbr, location: location,
                       colorHex: color, alternateColorHex: alt, logoURL: "https://a.espncdn.com/i/teamlogos/\(logo).png")
        }
        let arsenal = team("359", "Arsenal", "Arsenal", "ARS", "Arsenal", "e20520", "003399", "soccer/500/359")
        let chelsea = team("363", "Chelsea", "Chelsea", "CHE", "Chelsea", "144992", "FFFFFF", "soccer/500/363")
        let liverpool = team("364", "Liverpool", "Liverpool", "LIV", "Liverpool", "d11317", "FFFFFF", "soccer/500/364")
        let united = team("360", "Manchester United", "Man Utd", "MAN", "Manchester United", "da020e", "4169E1", "soccer/500/360")
        let city = team("382", "Manchester City", "Man City", "MNC", "Manchester City", "99c5ea", "000000", "soccer/500/382")
        let real = team("86", "Real Madrid", "Real Madrid", "RMA", "Real Madrid", "ffffff", "1B4D3E", "soccer/500/86")
        let bayern = team("132", "Bayern Munich", "Bayern", "MUN", "Bayern Munich", "dc052d", "1a1a1a", "soccer/500/132")
        let barca = team("83", "Barcelona", "Barcelona", "BAR", "Barcelona", "990000", "FCE38A", "soccer/500/83")
        let atleti = team("1068", "Atlético Madrid", "Atlético", "ATM", "Atlético Madrid", "ca3624", "000000", "soccer/500/1068")
        let inter = team("110", "Internazionale", "Inter Milan", "INT", "Internazionale", "00239c", "ffffff", "soccer/500/110")
        let juve = team("111", "Juventus", "Juventus", "JUV", "Juventus", "000000", "E8A2B0", "soccer/500/111")
        let dortmund = team("124", "Borussia Dortmund", "Dortmund", "DOR", "Borussia Dortmund", "ffee00", "272726", "soccer/500/124")
        let leverkusen = team("131", "Bayer Leverkusen", "Leverkusen", "B04", "Bayer Leverkusen", "DA0308", "f9fbfc", "soccer/500/131")
        let psg = team("160", "Paris Saint-Germain", "PSG", "PSG", "Paris Saint-Germain", "011F68", "ffffff", "soccer/500/160")
        let marseille = team("176", "Marseille", "Marseille", "OLM", "Marseille", "ffffff", "011F68", "soccer/500/176")
        let lakers = team("13", "Los Angeles Lakers", "Lakers", "LAL", "Los Angeles", "552583", "fdb927", "nba/500/lal")
        let celtics = team("2", "Boston Celtics", "Celtics", "BOS", "Boston", "008348", "ffffff", "nba/500/bos")
        let habs = team("10", "Montreal Canadiens", "Canadiens", "MTL", "Montreal", "c41230", "013a81", "nhl/500/mtl")
        let leafs = team("21", "Toronto Maple Leafs", "Maple Leafs", "TOR", "Toronto", "003e7e", "ffffff", "nhl/500/tor")
        let bills = team("2", "Buffalo Bills", "Bills", "BUF", "Buffalo", "00338d", "d50a0a", "nfl/500/buf")
        let chiefs = team("12", "Kansas City Chiefs", "Chiefs", "KC", "Kansas City", "e31837", "ffb612", "nfl/500/kc")
        let duke = team("150", "Duke Blue Devils", "Duke", "DUKE", "Duke", "00539b", "ffffff", "ncaa/500/150")
        let unc = team("153", "North Carolina Tar Heels", "North Carolina", "UNC", "North Carolina", "7bafd4", "13294b", "ncaa/500/153")

        let minute: TimeInterval = 60
        let hour: TimeInterval = 3600
        var list: [SportsFixture] = []
        var n = 0
        func add(_ league: SportsLeague, _ home: SportsTeam, _ away: SportsTeam, at offset: TimeInterval,
                 _ state: SportsFixture.State = .scheduled, _ status: String? = nil,
                 _ scores: (String, String)? = nil, venue: String) {
            n += 1
            list.append(SportsFixture(id: "\(league.rawValue):demo-\(n)", league: league,
                                      kickoff: now.addingTimeInterval(offset), home: home, away: away,
                                      state: state, statusText: status, homeScore: scores?.0, awayScore: scores?.1,
                                      venue: venue))
        }
        // Live now (demo-1 is the hero).
        add(.premierLeague, arsenal, chelsea, at: -70 * minute, .live, "67'", ("2", "1"), venue: "Emirates Stadium")
        add(.championsLeague, real, bayern, at: -52 * minute, .live, "HT", ("1", "1"), venue: "Santiago Bernabéu")
        add(.nba, celtics, lakers, at: -95 * minute, .live, "Q3 4:12", ("84", "79"), venue: "TD Garden")
        add(.nhl, leafs, habs, at: -60 * minute, .live, "2nd 8:41", ("3", "2"), venue: "Scotiabank Arena")
        // Later today.
        add(.premierLeague, liverpool, united, at: 2 * hour, venue: "Anfield")
        add(.nfl, chiefs, bills, at: 4 * hour, venue: "GEHA Field at Arrowhead Stadium")
        add(.collegeBasketball, duke, unc, at: 5 * hour, venue: "Cameron Indoor Stadium")
        // Coming up.
        add(.laLiga, barca, atleti, at: 26 * hour, venue: "Spotify Camp Nou")
        add(.serieA, inter, juve, at: 27 * hour, venue: "San Siro")
        add(.bundesliga, dortmund, leverkusen, at: 50 * hour, venue: "Signal Iduna Park")
        add(.championsLeague, city, psg, at: 74 * hour, venue: "Etihad Stadium")
        // Results.
        add(.ligue1, psg, marseille, at: -20 * hour, .finished, "FT", ("3", "0"), venue: "Parc des Princes")
        add(.premierLeague, united, city, at: -26 * hour, .finished, "FT", ("2", "2"), venue: "Old Trafford")
        fixtures = list

        // The channels showing them, as a provider's lineup names them.
        var stream = 9000
        func on(_ fixture: SportsFixture, _ names: [(String, SportsCountry?)]) -> [SportsBroadcast] {
            names.map { name, country in
                stream += 1
                let channel = LiveTVChannel(accountID: "demo", streamID: stream, number: stream - 8000, name: name,
                                            iconURL: nil, epgChannelID: nil, categoryID: "sports",
                                            hasArchive: false, archiveDays: 0, isAdult: false)
                let programme = LiveTVProgramme(channelKey: channel.guideKey,
                                                start: fixture.kickoff.addingTimeInterval(-30 * 60),
                                                stop: fixture.kickoff.addingTimeInterval(2.5 * 3600),
                                                title: "Live: \(fixture.title)", genre: .sports, flags: .live)
                return SportsBroadcast(channel: channel, programme: programme, country: country, strength: .certain)
            }
        }
        let f = list
        broadcasts = [
            f[0].id: on(f[0], [("UK | Sky Sports Premier League FHD", .uk), ("UK | Sky Sports Premier League HD", .uk),
                               ("UK | Sky Sports Premier League SD", .uk), ("UK | Sky Sports Main Event HD", .uk),
                               ("US | Peacock Premier League 01", .us), ("ES | DAZN 1 FHD", .es),
                               ("AR | beIN Sports 1 Premium HD", .mena), ("IE | Sky Sports Premier League HD", .ie)]),
            f[1].id: on(f[1], [("UK | TNT Sports 1 HD", .uk), ("UK | TNT Sports 1 SD", .uk),
                               ("ES | Movistar Liga de Campeones FHD", .es), ("DE | DAZN 1 HD", .de),
                               ("US | Paramount+ UCL 02", .us)]),
            f[2].id: on(f[2], [("UK | Sky Sports Mix HD", .uk), ("US | ESPN HD", .us), ("US | NBA TV HD", .us)]),
            f[3].id: on(f[3], [("CA | Sportsnet Ontario HD", .ca), ("CA | TSN 4 HD", .ca), ("US | ESPN 2 HD", .us)]),
            f[4].id: on(f[4], [("UK | Sky Sports Premier League FHD", .uk), ("US | NBC Sports HD", .us)]),
            f[5].id: on(f[5], [("UK | Sky Sports NFL HD", .uk), ("US | CBS Sports HD", .us), ("US | NFL Network HD", .us)]),
            f[6].id: on(f[6], [("US | ESPN HD", .us), ("UK | ESPN UK", .uk)]),
            f[7].id: on(f[7], [("UK | Premier Sports 1 HD", .uk), ("ES | M+ LaLiga FHD", .es)]),
            f[8].id: on(f[8], [("UK | TNT Sports 2 HD", .uk), ("IT | DAZN 1 IT", .it)]),
            f[9].id: on(f[9], [("UK | Sky Sports Football HD", .uk), ("DE | Sky Sport Bundesliga 1 HD", .de)]),
            f[10].id: on(f[10], [("UK | TNT Sports 1 HD", .uk), ("FR | Canal+ Foot", .fr)]),
        ]
    }
}
#endif
