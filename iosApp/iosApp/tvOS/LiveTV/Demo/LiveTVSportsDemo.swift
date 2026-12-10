#if os(tvOS) && DEBUG
import SwiftUI

/// Demo states 11–13 (screenshots): the Sports hub, Where to watch and the
/// country picker on fixed games and channels, with no request to ESPN or
/// to a provider. Kick-offs are set around the launch time so the hub has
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
            } else if state == "12" {
                SportsMatchView(fixtureID: LiveTVSportsDemoData.heroID, onWatch: { _, _ in },
                                onMultiview: { _ in }, onClose: {})
            } else {
                SportsHubView(onClose: {}, onWatch: { _, _ in }, onMultiview: { _ in })
            }
        }
        .ignoresSafeArea()
        .task {
            let data = LiveTVSportsDemoData(now: Date())
            SportsCenter.shared.installDemo(fixtures: data.fixtures, broadcasts: data.broadcasts, country: .uk)
            ready = true
        }
    }
}

struct LiveTVSportsDemoData {
    static let heroID = "premierLeague:demo-1"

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
                                                title: "Live: \(fixture.title)", genre: .sports)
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
