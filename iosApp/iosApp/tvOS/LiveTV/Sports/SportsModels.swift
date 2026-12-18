#if os(tvOS)
import Foundation

/// The competitions the Sports hub follows, in the order its league row
/// lists them: football first (the Premier League and the Champions League
/// leading), Formula 1, the UFC, then basketball, American football, ice
/// hockey and baseball. The viewer can hide any of them (Settings › Sports,
/// or Leagues in the hub): a hidden one is neither shown nor asked for.
/// Leagues added after the first ones start hidden (`offByDefault`), so
/// adding them didn't multiply the requests every hub makes.
enum SportsLeague: String, CaseIterable, Codable, Sendable, Identifiable {
    case premierLeague, championship, championsLeague, europaLeague
    case laLiga, serieA, bundesliga, ligue1, eredivisie, primeiraLiga, scottishPremiership, mls
    case formula1
    case ufc
    case nba, wnba, collegeBasketball
    case nfl, collegeFootball
    case nhl
    case mlb

    var id: String { rawValue }

    /// Off until the viewer turns them on in Leagues: each league shown is
    /// a few more requests to ESPN on every load.
    static let offByDefault: Set<SportsLeague> = [
        .championship, .europaLeague, .primeiraLiga, .scottishPremiership, .mls, .wnba, .collegeFootball, .mlb,
    ]

    /// The path in ESPN's public scoreboard (`/apis/site/v2/sports/{path}/scoreboard`).
    var espnPath: String {
        switch self {
        case .premierLeague: return "soccer/eng.1"
        case .championship: return "soccer/eng.2"
        case .championsLeague: return "soccer/uefa.champions"
        case .europaLeague: return "soccer/uefa.europa"
        case .laLiga: return "soccer/esp.1"
        case .serieA: return "soccer/ita.1"
        case .bundesliga: return "soccer/ger.1"
        case .ligue1: return "soccer/fra.1"
        case .eredivisie: return "soccer/ned.1"
        case .primeiraLiga: return "soccer/por.1"
        case .scottishPremiership: return "soccer/sco.1"
        case .mls: return "soccer/usa.1"
        case .formula1: return "racing/f1"
        case .ufc: return "mma/ufc"
        case .nba: return "basketball/nba"
        case .wnba: return "basketball/wnba"
        case .collegeBasketball: return "basketball/mens-college-basketball"
        case .nfl: return "football/nfl"
        case .collegeFootball: return "football/college-football"
        case .nhl: return "hockey/nhl"
        case .mlb: return "baseball/mlb"
        }
    }

    /// A North American league: games read "Away @ Home" and a club is
    /// known by its city and nickname. (MLS is football: home first.)
    var isNorthAmerican: Bool {
        switch self {
        case .nba, .wnba, .collegeBasketball, .nfl, .collegeFootball, .nhl, .mlb: return true
        default: return false
        }
    }

    /// College sports: ranked by a poll (AP Top 25), not a table, and teams
    /// go by their school's name.
    var isCollege: Bool { self == .collegeBasketball || self == .collegeFootball }

    /// Basketball, for the plays and stats worth showing.
    var isBasketball: Bool { self == .nba || self == .wnba || self == .collegeBasketball }

    /// American football, for the plays and stats worth showing.
    var isAmericanFootball: Bool { self == .nfl || self == .collegeFootball }

    /// Pro clubs' nicknames ("Grizzlies", "Maple Leafs") are unique in their
    /// league. College ones are not ("Wildcats"); the school's name is.
    var nicknamesAreUnique: Bool { isNorthAmerican && !isCollege }

    /// Sessions of a race weekend, not two teams: see `SportsRace`.
    var isMotorsport: Bool { self == .formula1 }

    /// Fight cards, not two teams: see `SportsFight`.
    var isCombat: Bool { self == .ufc }

    /// Clubs that play each other: tables, team pages, following, stats.
    var hasTeams: Bool { !isMotorsport && !isCombat }

    /// ESPN keeps a table (or a ranking) for it.
    var hasTable: Bool { !isCombat }

    /// The sport, as the league picker groups them.
    var sport: String {
        if espnPath.hasPrefix("soccer/") { return LiveTVText.string("livetv.sports.sport.football", "Football") }
        switch self {
        case .formula1: return LiveTVText.string("livetv.sports.sport.motorsport", "Motorsport")
        case .ufc: return LiveTVText.string("livetv.sports.sport.mma", "MMA")
        case .nba, .wnba, .collegeBasketball: return LiveTVText.string("livetv.sports.sport.basketball", "Basketball")
        case .nfl, .collegeFootball: return LiveTVText.string("livetv.sports.sport.americanFootball", "American Football")
        case .mlb: return LiveTVText.string("livetv.sports.sport.baseball", "Baseball")
        default: return LiveTVText.string("livetv.sports.sport.iceHockey", "Ice Hockey")
        }
    }

    var name: String {
        switch self {
        case .premierLeague: return LiveTVText.string("livetv.sports.league.pl", "Premier League")
        case .championship: return LiveTVText.string("livetv.sports.league.championship", "Championship")
        case .championsLeague: return LiveTVText.string("livetv.sports.league.ucl", "Champions League")
        case .europaLeague: return LiveTVText.string("livetv.sports.league.uel", "Europa League")
        case .laLiga: return "LaLiga"
        case .serieA: return "Serie A"
        case .bundesliga: return "Bundesliga"
        case .ligue1: return "Ligue 1"
        case .eredivisie: return "Eredivisie"
        case .primeiraLiga: return "Primeira Liga"
        case .scottishPremiership: return LiveTVText.string("livetv.sports.league.spfl", "Scottish Premiership")
        case .mls: return "MLS"
        case .formula1: return "Formula 1"
        case .ufc: return "UFC"
        case .nba: return "NBA"
        case .wnba: return "WNBA"
        case .collegeBasketball: return LiveTVText.string("livetv.sports.league.ncaab", "College Basketball")
        case .nfl: return "NFL"
        case .collegeFootball: return LiveTVText.string("livetv.sports.league.ncaaf", "College Football")
        case .nhl: return "NHL"
        case .mlb: return "MLB"
        }
    }

    /// How guides name the competition (normalised, see `SportsText`): a
    /// listing that names one team and the competition is a weaker match.
    /// Whole words, and never one another sport shares (a bare "ncaa" used
    /// to stand for college basketball, and the same schools play football).
    var guideKeywords: [String] {
        switch self {
        case .premierLeague: return ["premier league", "epl"]
        case .championship: return ["efl championship", "sky bet championship"]
        case .championsLeague: return ["champions league", "ucl"]
        case .europaLeague: return ["europa league", "uel"]
        case .laLiga: return ["laliga", "la liga", "liga ea sports", "primera division"]
        case .serieA: return ["serie a"]
        case .bundesliga: return ["bundesliga"]
        case .ligue1: return ["ligue 1", "ligue1"]
        case .eredivisie: return ["eredivisie"]
        case .primeiraLiga: return ["primeira liga", "liga portugal"]
        case .scottishPremiership: return ["scottish premiership", "spfl"]
        case .mls: return ["mls", "major league soccer"]
        case .formula1: return ["formula 1", "formula one", "f1", "grand prix"]
        case .ufc: return ["ufc", "mma", "fight night"]
        case .nba: return ["nba"]
        case .wnba: return ["wnba"]
        case .collegeBasketball: return ["college basketball", "ncaa basketball", "ncaab", "ncaam"]
        case .nfl: return ["nfl"]
        case .collegeFootball: return ["college football", "ncaa football", "ncaaf", "cfb"]
        case .nhl: return ["nhl"]
        case .mlb: return ["mlb", "major league baseball"]
        }
    }
}

struct SportsTeam: Codable, Hashable, Sendable {
    var id: String
    /// "Manchester United", "Memphis Grizzlies".
    var name: String
    /// "Man United", "Grizzlies".
    var shortName: String
    var abbreviation: String
    /// "Memphis" (pro), "Duke" (college), the club's town (football).
    var location: String?
    /// `RRGGBB`, no `#`.
    var colorHex: String?
    var alternateColorHex: String?
    var logoURL: String?
}

struct SportsFixture: Codable, Hashable, Sendable, Identifiable {
    enum State: String, Codable, Sendable { case scheduled, live, finished, postponed }

    /// `league:espnEventID`.
    var id: String
    var league: SportsLeague
    var kickoff: Date
    var home: SportsTeam
    var away: SportsTeam
    var state: State
    /// While live: "67'", "HT", "Q3 4:12". Finished: "FT", "Final".
    var statusText: String?
    var homeScore: String?
    var awayScore: String?
    var venue: String?
    /// A Formula 1 session: the Grand Prix, which session, and who leads.
    /// `home` and `away` then both hold the Grand Prix (as a "team" with
    /// the F1 mark), so code that only needs a colour or crest still works.
    var race: SportsRace? = nil
    /// The competition when it isn't `league` (a team page lists a club's
    /// cup games under its league): "EFL Cup", "UCL".
    var competition: String? = nil
    /// A UFC card: the event and its main event. `home` and `away` are the
    /// main event's fighters (red and blue corner); once it is decided their
    /// "scores" are "W" and "L".
    var fight: SportsFight? = nil

    /// Two clubs (not a race session or a fight card): team pages,
    /// following, standings and match stats apply.
    var hasTeams: Bool { race == nil && fight == nil }

    var isLive: Bool { state == .live }
    var hasScore: Bool { state == .live || state == .finished }

    /// "Arsenal v Chelsea" (football) or "Bucks @ Grizzlies" (North America).
    var title: String {
        if let race { return "\(race.grandPrix) · \(race.sessionName)" }
        if let fight { return "\(fight.event): \(home.shortName) v \(away.shortName)" }
        return league.isNorthAmerican ? "\(away.shortName) @ \(home.shortName)" : "\(home.shortName) v \(away.shortName)"
    }
}

/// One session of a Formula 1 weekend.
struct SportsRace: Codable, Hashable, Sendable {
    /// "Monaco GP", "Abu Dhabi GP" (the title sponsor dropped).
    var grandPrix: String
    /// ESPN's session code: FP1, FP2, FP3, SS (sprint qualifying), SR
    /// (sprint), Qual, Race.
    var session: String
    /// The top three so far or at the end ("M. Verstappen"), once it starts.
    var leaders: [String] = []

    var sessionName: String {
        switch session.uppercased() {
        case "FP1": return LiveTVText.string("livetv.sports.f1.fp1", "Practice 1")
        case "FP2": return LiveTVText.string("livetv.sports.f1.fp2", "Practice 2")
        case "FP3": return LiveTVText.string("livetv.sports.f1.fp3", "Practice 3")
        case "SS", "SQ": return LiveTVText.string("livetv.sports.f1.sprintQualifying", "Sprint Qualifying")
        case "SR", "SPRINT": return LiveTVText.string("livetv.sports.f1.sprint", "Sprint")
        case "QUAL", "Q": return LiveTVText.string("livetv.sports.f1.qualifying", "Qualifying")
        case "RACE": return LiveTVText.string("livetv.sports.f1.race", "Race")
        default: return session
        }
    }

    /// How guides name the session (normalised).
    var guideWords: [String] {
        switch session.uppercased() {
        case "FP1": return ["practice 1", "first practice", "fp1"]
        case "FP2": return ["practice 2", "second practice", "fp2"]
        case "FP3": return ["practice 3", "third practice", "fp3"]
        case "SS", "SQ": return ["sprint qualifying", "sprint shootout"]
        case "SR", "SPRINT": return ["sprint"]
        case "QUAL", "Q": return ["qualifying"]
        default: return ["race"]
        }
    }

    /// The Grand Prix without its title sponsor: ESPN writes "Etihad Airways
    /// Abu Dhabi GP"; guides write "Abu Dhabi Grand Prix".
    static func grandPrixName(_ espnShortName: String) -> String {
        let name = espnShortName.trimmingCharacters(in: .whitespaces)
        let lower = name.lowercased()
        for place in places.sorted(by: { $0.count > $1.count }) where lower.hasSuffix("\(place.lowercased()) gp") {
            return "\(place) GP"
        }
        return name
    }

    /// The race names on the calendar, as they come before "GP".
    static let places = [
        "Australian", "Chinese", "Japanese", "Bahrain", "Saudi Arabian", "Miami", "Emilia Romagna", "Monaco",
        "Spanish", "Barcelona-Catalunya", "Canadian", "Austrian", "British", "Belgian", "Hungarian", "Dutch",
        "Italian", "Madrid", "Azerbaijan", "Singapore", "United States", "Mexico City", "São Paulo", "Brazilian",
        "Las Vegas", "Qatar", "Abu Dhabi", "Portuguese", "Turkish", "French", "German", "Russian",
    ]

    /// The F1 mark, standing in for both teams of a session.
    static func team(grandPrix: String, city: String?) -> SportsTeam {
        SportsTeam(id: "f1", name: grandPrix.replacingOccurrences(of: " GP", with: " Grand Prix"),
                   shortName: grandPrix, abbreviation: "F1", location: city,
                   colorHex: "e10600", alternateColorHex: "ffffff",
                   logoURL: "https://a.espncdn.com/i/teamlogos/leagues/500/f1.png")
    }
}

/// A UFC event, shown as one fixture: the card's name and its main event.
struct SportsFight: Codable, Hashable, Sendable {
    /// "UFC 310", "UFC Fight Night".
    var event: String
    /// The main event's division ("Flyweight"), if the feed names it.
    var weightClass: String?
    /// Bouts on the card.
    var bouts: Int
    /// How the main event ended, once it has: "KO/TKO · R2", "Decision".
    var method: String?

    /// "UFC 310: Pantoja vs. Asakura" → "UFC 310"; a name with no colon
    /// is kept whole.
    static func eventName(_ name: String) -> String {
        let head = name.split(separator: ":", maxSplits: 1).first.map(String.init) ?? name
        return head.trimmingCharacters(in: .whitespaces)
    }

    /// The name a fighter goes by: the surname ("A. Pantoja" → "Pantoja",
    /// "Khalil Rountree Jr." → "Rountree"), or the whole name if it is one word.
    static func surname(shortName: String?, displayName: String) -> String {
        let suffixes: Set<String> = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv"]
        func clean(_ words: [String]) -> [String] { words.filter { !suffixes.contains($0.lowercased()) } }
        if let shortName, let dot = shortName.range(of: ". ") {
            let rest = clean(shortName[dot.upperBound...].split(separator: " ").map(String.init))
            if !rest.isEmpty { return rest.joined(separator: " ") }
        }
        let words = clean(displayName.split(separator: " ").map(String.init))
        return words.count > 1 ? words.dropFirst().joined(separator: " ") : displayName
    }

    /// A fighter standing in for a team: their corner's colour and their flag.
    static func fighter(id: String, name: String, surname: String, flagURL: String?, redCorner: Bool) -> SportsTeam {
        SportsTeam(id: "fighter:\(id)", name: name, shortName: surname,
                   abbreviation: String(surname.prefix(3)).uppercased(), location: nil,
                   colorHex: redCorner ? "d20a0a" : "1f5fbf", alternateColorHex: "ffffff", logoURL: flagURL)
    }
}

/// One line of a fixture on a card: a team and its score, or for a race
/// the Grand Prix, then the session and who leads it.
struct SportsFixtureLine: Hashable {
    /// Its crest (none on a race's session line).
    var team: SportsTeam?
    var text: String
    var trailing: String?
}

extension SportsFixture {
    func lines(hideScores: Bool) -> [SportsFixtureLine] {
        if let race {
            let leader = hasScore && !hideScores ? race.leaders.first.map { "P1 \($0)" } : nil
            return [SportsFixtureLine(team: home, text: race.grandPrix, trailing: nil),
                    SportsFixtureLine(team: nil, text: race.sessionName, trailing: leader)]
        }
        let score = SportsFormat.score(self, hidden: hideScores)
        return [SportsFixtureLine(team: home, text: home.shortName, trailing: score?.home),
                SportsFixtureLine(team: away, text: away.shortName, trailing: score?.away)]
    }
}

/// Where the viewer watches from: that country's channels are listed
/// first for every match, the rest after it grouped by country.
enum SportsCountry: String, CaseIterable, Codable, Sendable, Identifiable {
    case uk, ie, us, ca, es, it, de, fr, nl, pt, mena, au

    var id: String { rawValue }

    /// The two-letter mark shown on chips and tiles.
    var code: String {
        switch self {
        case .uk: return "UK"
        case .mena: return "AR"
        default: return rawValue.uppercased()
        }
    }

    var name: String {
        switch self {
        case .uk: return LiveTVText.string("livetv.sports.country.uk", "United Kingdom")
        case .ie: return LiveTVText.string("livetv.sports.country.ie", "Ireland")
        case .us: return LiveTVText.string("livetv.sports.country.us", "United States")
        case .ca: return LiveTVText.string("livetv.sports.country.ca", "Canada")
        case .es: return LiveTVText.string("livetv.sports.country.es", "Spain")
        case .it: return LiveTVText.string("livetv.sports.country.it", "Italy")
        case .de: return LiveTVText.string("livetv.sports.country.de", "Germany")
        case .fr: return LiveTVText.string("livetv.sports.country.fr", "France")
        case .nl: return LiveTVText.string("livetv.sports.country.nl", "Netherlands")
        case .pt: return LiveTVText.string("livetv.sports.country.pt", "Portugal")
        case .mena: return LiveTVText.string("livetv.sports.country.mena", "Middle East")
        case .au: return LiveTVText.string("livetv.sports.country.au", "Australia")
        }
    }

    /// The broadcasters the picker names, so the choice is obvious.
    var examples: String {
        switch self {
        case .uk: return "Sky Sports, TNT Sports, Premier Sports"
        case .ie: return "Sky Sports, Premier Sports, Virgin Media"
        case .us: return "ESPN, NFL Network, NBA TV, Peacock"
        case .ca: return "TSN, Sportsnet, fuboTV"
        case .es: return "DAZN, Movistar Plus+"
        case .it: return "DAZN, Sky Sport"
        case .de: return "Sky Sport, DAZN"
        case .fr: return "Canal+, beIN Sports, Ligue 1+"
        case .nl: return "ESPN, Ziggo Sport"
        case .pt: return "Sport TV, DAZN"
        case .mena: return "beIN Sports"
        case .au: return "Optus Sport, ESPN, beIN Sports"
        }
    }

    /// The Apple TV's region, when it is one of these.
    static func suggested(regionCode: String? = Locale.current.region?.identifier) -> SportsCountry {
        switch regionCode?.uppercased() {
        case "GB": return .uk
        case "IE": return .ie
        case "US": return .us
        case "CA": return .ca
        case "ES": return .es
        case "IT": return .it
        case "DE", "AT", "CH": return .de
        case "FR", "BE", "LU": return .fr
        case "NL": return .nl
        case "PT": return .pt
        case "AE", "SA", "QA", "KW", "BH", "OM", "EG", "JO", "MA": return .mena
        case "AU", "NZ": return .au
        default: return .uk
        }
    }
}
#endif
