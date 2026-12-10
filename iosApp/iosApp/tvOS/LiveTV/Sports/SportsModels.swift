#if os(tvOS)
import Foundation

/// The competitions the Sports hub follows, in the order its league row
/// lists them: European football first (the Premier League and the
/// Champions League leading), then the North American leagues.
enum SportsLeague: String, CaseIterable, Codable, Sendable, Identifiable {
    case premierLeague, championsLeague, laLiga, serieA, bundesliga, ligue1, eredivisie
    case nba, nfl, nhl, collegeBasketball

    var id: String { rawValue }

    /// The path in ESPN's public scoreboard (`/apis/site/v2/sports/{path}/scoreboard`).
    var espnPath: String {
        switch self {
        case .premierLeague: return "soccer/eng.1"
        case .championsLeague: return "soccer/uefa.champions"
        case .laLiga: return "soccer/esp.1"
        case .serieA: return "soccer/ita.1"
        case .bundesliga: return "soccer/ger.1"
        case .ligue1: return "soccer/fra.1"
        case .eredivisie: return "soccer/ned.1"
        case .nba: return "basketball/nba"
        case .nfl: return "football/nfl"
        case .nhl: return "hockey/nhl"
        case .collegeBasketball: return "basketball/mens-college-basketball"
        }
    }

    /// A North American league: games read "Away @ Home" and a club is
    /// known by its city and nickname.
    var isNorthAmerican: Bool {
        switch self {
        case .nba, .nfl, .nhl, .collegeBasketball: return true
        default: return false
        }
    }

    /// Pro clubs' nicknames ("Grizzlies", "Maple Leafs") are unique in their
    /// league. College ones are not ("Wildcats"); the school's name is.
    var nicknamesAreUnique: Bool { isNorthAmerican && self != .collegeBasketball }

    var name: String {
        switch self {
        case .premierLeague: return LiveTVText.string("livetv.sports.league.pl", "Premier League")
        case .championsLeague: return LiveTVText.string("livetv.sports.league.ucl", "Champions League")
        case .laLiga: return "LaLiga"
        case .serieA: return "Serie A"
        case .bundesliga: return "Bundesliga"
        case .ligue1: return "Ligue 1"
        case .eredivisie: return "Eredivisie"
        case .nba: return "NBA"
        case .nfl: return "NFL"
        case .nhl: return "NHL"
        case .collegeBasketball: return LiveTVText.string("livetv.sports.league.ncaab", "College Basketball")
        }
    }

    /// How guides name the competition (normalised, see `SportsText`): a
    /// listing that names one team and the competition is a weaker match.
    var guideKeywords: [String] {
        switch self {
        case .premierLeague: return ["premier league", "epl"]
        case .championsLeague: return ["champions league", "ucl"]
        case .laLiga: return ["laliga", "la liga", "liga ea sports", "primera division"]
        case .serieA: return ["serie a"]
        case .bundesliga: return ["bundesliga"]
        case .ligue1: return ["ligue 1", "ligue1"]
        case .eredivisie: return ["eredivisie"]
        case .nba: return ["nba"]
        case .nfl: return ["nfl"]
        case .nhl: return ["nhl"]
        case .collegeBasketball: return ["college basketball", "ncaa basketball", "ncaab", "ncaa"]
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

    var isLive: Bool { state == .live }
    var hasScore: Bool { state == .live || state == .finished }

    /// "Arsenal v Chelsea" (football) or "Bucks @ Grizzlies" (North America).
    var title: String {
        league.isNorthAmerican ? "\(away.shortName) @ \(home.shortName)" : "\(home.shortName) v \(away.shortName)"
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
