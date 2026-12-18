#if os(tvOS)
import Foundation

/// ESPN's game summary, standings and team schedules, for the Match
/// Centre, Form & H2H, league tables and team pages. Every request goes
/// through `SportsRequestGate.espn`; `SportsInsights` decides when one is
/// needed at all.
///
/// - Summary: `site/v2/sports/{path}/summary?event={id}` (one per game page)
/// - Table: `v2/sports/{path}/standings` (college basketball: the AP Top 25
///   from `site/v2/.../rankings`; its standings are 6 MB)
/// - Team: `site/v2/sports/{path}/teams/{id}/schedule` (football clubs
///   also `?fixture=true`, which lists the games to come)
///
/// The feed is undocumented and its shapes vary by sport, so decoding is
/// lenient: a field it doesn't recognise drops that one item, not the page.
struct SportsInsightClient: Sendable {
    var transport: LiveTVTransport = LiveTVURLSessionTransport.shared
    var gate: SportsRequestGate = .espn
    var siteURL = URL(string: "https://site.api.espn.com/apis/site/v2/sports")!
    var standingsURL = URL(string: "https://site.api.espn.com/apis/v2/sports")!

    func summaryURL(_ fixture: SportsFixture) -> URL {
        var components = URLComponents(url: siteURL.appendingPathComponent(fixture.league.espnPath).appendingPathComponent("summary"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "event", value: SportsLeague.eventID(of: fixture.id))]
        return components.url!
    }

    func tableURL(_ league: SportsLeague) -> URL {
        if league.isCollege {
            return siteURL.appendingPathComponent(league.espnPath).appendingPathComponent("rankings")
        }
        return standingsURL.appendingPathComponent(league.espnPath).appendingPathComponent("standings")
    }

    func scheduleURLs(teamID: String, league: SportsLeague) -> [URL] {
        let base = siteURL.appendingPathComponent(league.espnPath).appendingPathComponent("teams")
            .appendingPathComponent(teamID).appendingPathComponent("schedule")
        guard league.isFootball else { return [base] }
        var upcoming = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        upcoming.queryItems = [URLQueryItem(name: "fixture", value: "true")]
        return [base, upcoming.url!]
    }

    func details(for fixture: SportsFixture) async throws -> SportsMatchDetails {
        let data = try await SportsHTTP.get(summaryURL(fixture), gate: gate, transport: transport)
        return try Self.parseSummary(data, fixture: fixture)
    }

    func table(_ league: SportsLeague) async throws -> SportsTable {
        let data = try await SportsHTTP.get(tableURL(league), gate: gate, transport: transport)
        return league.isCollege ? try Self.parseRankings(data, league: league) : try Self.parseStandings(data, league: league)
    }

    func schedule(teamID: String, league: SportsLeague, now: Date = Date()) async throws -> SportsTeamSchedule {
        var all: [SportsFixture] = []
        for url in scheduleURLs(teamID: teamID, league: league) {
            let data = try await SportsHTTP.get(url, gate: gate, transport: transport)
            all += try Self.parseSchedule(data, league: league)
        }
        return Self.split(all, now: now)
    }

    /// Games to come (soonest first) and results (newest first), each game once.
    static func split(_ fixtures: [SportsFixture], now: Date) -> SportsTeamSchedule {
        var seen = Set<String>()
        let unique = fixtures.filter { seen.insert($0.id).inserted }
        let upcoming = unique.filter { $0.state == .live || ($0.state == .scheduled && $0.kickoff > now.addingTimeInterval(-4 * 3600)) }
            .sorted { $0.kickoff < $1.kickoff }
        let results = unique.filter { $0.state == .finished }.sorted { $0.kickoff > $1.kickoff }
        return SportsTeamSchedule(upcoming: upcoming, results: results)
    }

    // MARK: Summary

    static func parseSummary(_ data: Data, fixture: SportsFixture) throws -> SportsMatchDetails {
        let summary = try JSONDecoder().decode(Summary.self, from: data)
        var details = SportsMatchDetails()
        details.plays = plays(summary, fixture: fixture)
        details.stats = stats(summary, fixture: fixture)
        details.leaders = leaders(summary, fixture: fixture)
        details.form = (summary.lastFiveGames?.elements ?? []).compactMap { entry in
            guard let teamID = entry.team?.id?.value else { return nil }
            let games = (entry.events?.elements ?? []).compactMap { event -> (Date?, SportsFormGame)? in
                guard let result = event.gameResult?.uppercased(), ["W", "D", "L", "T"].contains(result) else { return nil }
                let date = event.gameDate.flatMap(SportsScoreboardClient.parseDate)
                return (date, SportsFormGame(result: result == "T" ? "D" : result,
                                             opponent: event.opponent?.displayName ?? event.opponent?.abbreviation ?? "",
                                             opponentAbbreviation: event.opponent?.abbreviation ?? "",
                                             venue: event.atVs == "@" ? "@" : "v", score: event.score, date: date))
            }
            let sorted = games.sorted { ($0.0 ?? .distantPast) < ($1.0 ?? .distantPast) }.map(\.1)
            return sorted.isEmpty ? nil : SportsTeamForm(teamID: teamID, games: Array(sorted.suffix(5)))
        }
        let series = summary.seasonseries?.elements ?? []
        if let chosen = series.first(where: { $0.type == "head-to-head" && !($0.events?.elements ?? []).isEmpty })
            ?? series.first(where: { !($0.events?.elements ?? []).isEmpty }) {
            details.seriesSummary = chosen.summary
            details.meetings = (chosen.events?.elements ?? []).compactMap(meeting).sorted {
                ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
            }.prefix(5).map { $0 }
        }
        if let home = summary.predictor?.homeTeam?.gameProjection?.value.flatMap(Double.init),
           let away = summary.predictor?.awayTeam?.gameProjection?.value.flatMap(Double.init) {
            details.homeWinChance = home
            details.awayWinChance = away
        }
        details.injuries = (summary.injuries?.elements ?? []).flatMap { team -> [SportsInjury] in
            guard let teamID = team.team?.id?.value else { return [] }
            return (team.injuries?.elements ?? []).prefix(6).compactMap { injury in
                guard let name = injury.athlete?.shortName ?? injury.athlete?.displayName else { return nil }
                return SportsInjury(teamID: teamID, name: name, status: injury.status ?? "",
                                    position: injury.athlete?.position?.abbreviation)
            }
        }
        return details
    }

    private static func meeting(_ event: SeriesEvent) -> SportsMeeting? {
        let completed = event.statusType?.completed == true || event.status == "post"
        guard completed, let competitors = event.competitors?.elements,
              let home = competitors.first(where: { $0.homeAway == "home" }),
              let away = competitors.first(where: { $0.homeAway == "away" }),
              let homeTeam = home.team?.sportsTeam(), let awayTeam = away.team?.sportsTeam() else { return nil }
        return SportsMeeting(id: event.id?.value ?? UUID().uuidString,
                             date: event.date.flatMap(SportsScoreboardClient.parseDate),
                             home: homeTeam, away: awayTeam, homeScore: home.score?.value, awayScore: away.score?.value,
                             competition: event.competitionName)
    }

    /// "Q3", "P2", "H1", "OT", "Inn 7".
    static func periodLabel(_ number: Int?, league: SportsLeague) -> String {
        guard let number else { return "" }
        switch league {
        case .nhl: return number <= 3 ? "P\(number)" : (number == 4 ? "OT" : "SO")
        case .collegeBasketball: return number <= 2 ? "H\(number)" : "OT"
        // Baseball has innings, extra ones included, never overtime.
        case .mlb: return "Inn \(number)"
        default: return number <= 4 ? "Q\(number)" : "OT"
        }
    }

    private static func plays(_ summary: Summary, fixture: SportsFixture) -> [SportsPlay] {
        let league = fixture.league
        if !league.hasTeams { return [] }
        if league.isFootball {
            var homeGoals = 0, awayGoals = 0
            var out: [SportsPlay] = []
            let events = (summary.keyEvents?.elements ?? []).sorted { ($0.clock?.value ?? 0) < ($1.clock?.value ?? 0) }
            for (index, event) in events.enumerated() {
                let type = (event.type?.type ?? "").lowercased()
                let people = (event.participants?.elements ?? []).compactMap { $0.athlete?.displayName ?? $0.athlete?.shortName }
                let teamID = event.team?.id?.value
                let clock = event.clock?.displayValue ?? ""
                let id = event.id?.value ?? "\(index)"
                let isGoal = !(event.shootout ?? false) && (type.hasPrefix("goal") || type.contains("penalty---scored")
                    || type.contains("own-goal") || event.scoringPlay == true)
                if isGoal {
                    if teamID == fixture.home.id { homeGoals += 1 } else if teamID == fixture.away.id { awayGoals += 1 }
                    var name = people.first ?? event.shortText ?? event.type?.text ?? ""
                    if type.contains("penalty") {
                        name += " " + LiveTVText.string("livetv.sports.penaltyMark", "(pen)")
                    } else if type.contains("own-goal") {
                        name += " " + LiveTVText.string("livetv.sports.ownGoalMark", "(o.g.)")
                    }
                    let assist = people.count > 1 ? LiveTVText.string("livetv.sports.assist", "Assist: \(people[1])") : nil
                    out.append(SportsPlay(id: id, kind: .goal, clock: clock, teamID: teamID, title: name, detail: assist,
                                          score: "\(homeGoals)–\(awayGoals)"))
                } else if type.contains("yellow-card") || type.contains("red-card") || type.contains("yellow-red") {
                    let red = type.contains("red")
                    out.append(SportsPlay(id: id, kind: red ? .redCard : .yellowCard, clock: clock, teamID: teamID,
                                          title: people.first ?? event.shortText ?? "",
                                          detail: red ? LiveTVText.string("livetv.sports.redCard", "Red card")
                                              : LiveTVText.string("livetv.sports.yellowCard", "Yellow card")))
                } else if type.contains("substitution"), let on = people.first {
                    let title = people.count > 1 ? LiveTVText.string("livetv.sports.subOnFor", "\(on) on for \(people[1])") : on
                    out.append(SportsPlay(id: id, kind: .substitution, clock: clock, teamID: teamID, title: title))
                }
            }
            return out.reversed()
        }
        // North America: the scoring plays (all of them in the NFL and NHL,
        // the last fifteen baskets in basketball).
        let scoring = summary.scoringPlays?.elements
            ?? (summary.plays?.elements ?? []).filter { $0.scoringPlay == true }
        let isBasketball = league.isBasketball
        let chosen = isBasketball ? Array(scoring.suffix(15)) : scoring
        return chosen.enumerated().map { index, play in
            let clock = [periodLabel(play.period?.number, league: league), play.clock?.displayValue ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
            let usesType = league.isAmericanFootball
            let title = (usesType ? play.type?.text : play.text) ?? play.text ?? play.type?.text ?? ""
            let score = play.homeScore?.value.flatMap { h in play.awayScore?.value.map { "\(h)–\($0)" } }
            return SportsPlay(id: play.id?.value ?? "\(index)", kind: .score, clock: clock, teamID: play.team?.id?.value,
                              title: title, detail: usesType ? play.text : nil, score: score)
        }.reversed()
    }

    /// The team stats worth a bar, per sport, in order; any other sport
    /// shows the feed's first seven.
    static func statKeys(_ league: SportsLeague) -> [String]? {
        if league.isFootball {
            return ["possessionPct", "totalShots", "shotsOnTarget", "wonCorners", "foulsCommitted", "yellowCards", "saves"]
        }
        switch league {
        case .nba, .wnba, .collegeBasketball:
            return ["fieldGoalPct", "threePointFieldGoalPct", "freeThrowPct", "totalRebounds", "assists", "turnovers", "steals", "blocks"]
        case .nfl, .collegeFootball:
            return ["totalYards", "netPassingYards", "rushingYards", "firstDowns", "thirdDownEff", "turnovers", "possessionTime"]
        default:
            return nil
        }
    }

    private static func statLabel(_ name: String, feedLabel: String?) -> String {
        switch name {
        case "possessionPct": return LiveTVText.string("livetv.sports.stat.possession", "Possession")
        case "totalShots": return LiveTVText.string("livetv.sports.stat.shots", "Shots")
        case "shotsOnTarget": return LiveTVText.string("livetv.sports.stat.onTarget", "On target")
        case "wonCorners": return LiveTVText.string("livetv.sports.stat.corners", "Corners")
        case "foulsCommitted": return LiveTVText.string("livetv.sports.stat.fouls", "Fouls")
        case "yellowCards": return LiveTVText.string("livetv.sports.stat.yellowCards", "Yellow cards")
        case "saves": return LiveTVText.string("livetv.sports.stat.saves", "Saves")
        case "passAccuracy": return LiveTVText.string("livetv.sports.stat.passAccuracy", "Pass accuracy")
        default: return feedLabel ?? name
        }
    }

    private static func stats(_ summary: Summary, fixture: SportsFixture) -> [SportsStatLine] {
        let teams = summary.boxscore?.teams?.elements ?? []
        func side(_ homeAway: String, id: String) -> [String: Stat] {
            let team = teams.first { $0.homeAway == homeAway } ?? teams.first { $0.team?.id?.value == id }
            var out: [String: Stat] = [:]
            for stat in team?.statistics?.elements ?? [] { if let name = stat.name { out[name] = stat } }
            return out
        }
        let home = side("home", id: fixture.home.id)
        let away = side("away", id: fixture.away.id)
        guard !home.isEmpty, !away.isEmpty else { return [] }
        let order = statKeys(fixture.league)
            ?? (teams.first?.statistics?.elements ?? []).compactMap(\.name).prefix(7).map { $0 }
        var lines: [SportsStatLine] = []
        for name in order {
            guard let h = home[name]?.displayValue?.value, let a = away[name]?.displayValue?.value else { continue }
            let percent = name.hasSuffix("Pct")
            let hv = percent && !h.hasSuffix("%") ? h + "%" : h
            let av = percent && !a.hasSuffix("%") ? a + "%" : a
            lines.append(SportsStatLine(id: name, label: statLabel(name, feedLabel: home[name]?.label),
                                        home: hv, away: av, homeShare: share(h, a)))
        }
        // Pass accuracy from the pass counts (the feed's own is rounded to 0.8).
        if fixture.league.isFootball,
           let hp = number(home["accuratePasses"]?.displayValue?.value), let ht = number(home["totalPasses"]?.displayValue?.value),
           let ap = number(away["accuratePasses"]?.displayValue?.value), let at = number(away["totalPasses"]?.displayValue?.value),
           ht > 0, at > 0 {
            let h = Int((hp / ht * 100).rounded()), a = Int((ap / at * 100).rounded())
            lines.append(SportsStatLine(id: "passAccuracy", label: statLabel("passAccuracy", feedLabel: nil),
                                        home: "\(h)%", away: "\(a)%", homeShare: share("\(h)", "\(a)")))
        }
        return lines
    }

    /// The leading number in "58%", "5-12", "0.8"; "31:12" as seconds.
    static func number(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: ":")
        if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { return m * 60 + s }
        let leading = text.prefix { $0.isNumber || $0 == "." }
        return Double(leading)
    }

    static func share(_ home: String, _ away: String) -> Double {
        guard let h = number(home), let a = number(away), h + a > 0 else { return 0.5 }
        return h / (h + a)
    }

    private static func leaders(_ summary: Summary, fixture: SportsFixture) -> [SportsLeader] {
        (summary.leaders?.elements ?? []).prefix(2).flatMap { team -> [SportsLeader] in
            (team.leaders?.elements ?? []).prefix(3).compactMap { category in
                guard let top = category.leaders?.elements.first,
                      let name = top.athlete?.shortName ?? top.athlete?.displayName,
                      let value = top.displayValue else { return nil }
                return SportsLeader(teamID: team.team?.id?.value, category: category.displayName ?? category.name ?? "",
                                    name: name, value: value)
            }
        }
    }

    // MARK: Tables

    /// The columns a league's table shows (the feed's stat names).
    static func columns(_ league: SportsLeague) -> (columns: [SportsTable.Column], emphasis: Int?) {
        func c(_ key: String, _ label: String) -> SportsTable.Column { SportsTable.Column(key: key, label: label) }
        if league.isFootball {
            return ([c("gamesPlayed", "P"), c("wins", "W"), c("ties", "D"), c("losses", "L"), c("pointsFor", "GF"),
                     c("pointsAgainst", "GA"), c("pointDifferential", "GD"), c("points", "Pts")], 7)
        }
        switch league {
        case .formula1: return ([c("championshipPts", "PTS")], 0)
        case .nfl:
            return ([c("wins", "W"), c("losses", "L"), c("ties", "T"), c("winPercent", "PCT"), c("pointsFor", "PF"),
                     c("pointsAgainst", "PA"), c("streak", "STRK")], nil)
        case .nhl:
            return ([c("gamesPlayed", "GP"), c("wins", "W"), c("losses", "L"), c("otLosses", "OTL"), c("points", "PTS"),
                     c("streak", "STRK")], 4)
        case .collegeBasketball, .collegeFootball:
            return ([c("record", "REC"), c("points", "PTS"), c("previous", "PREV")], nil)
        default:
            return ([c("wins", "W"), c("losses", "L"), c("winPercent", "PCT"), c("gamesBehind", "GB"), c("streak", "STRK")], nil)
        }
    }

    static func parseStandings(_ data: Data, league: SportsLeague) throws -> SportsTable {
        let root = try JSONDecoder().decode(StandingsNode.self, from: data)
        var leaves: [StandingsNode] = []
        func walk(_ node: StandingsNode) {
            if !(node.standings?.entries?.elements ?? []).isEmpty { leaves.append(node) }
            for child in node.children?.elements ?? [] { walk(child) }
        }
        walk(root)
        let (columns, emphasis) = columns(league)
        let groups = leaves.map { node -> SportsTable.Group in
            let entries = node.standings?.entries?.elements ?? []
            var rows = entries.enumerated().compactMap { index, entry -> (Int?, SportsTable.Row)? in
                guard let team = entry.team?.sportsTeam() ?? entry.athlete?.sportsTeam() else { return nil }
                var stats: [String: String] = [:]
                for stat in entry.stats?.elements ?? [] {
                    if let name = stat.name, let value = stat.displayValue?.value ?? stat.value?.value { stats[name] = value }
                }
                if stats["championshipPts"] == nil { stats["championshipPts"] = stats["points"] }
                let ranked = (stats["rank"] ?? stats["playoffSeed"]).flatMap { Int(Double($0) ?? 0) }.flatMap { $0 > 0 ? $0 : nil }
                let values = columns.map { stats[$0.key].flatMap { $0.isEmpty ? nil : $0 } ?? "–" }
                return (ranked, SportsTable.Row(rank: ranked ?? index + 1, team: team, values: values,
                                                note: entry.note?.description, noteColorHex: entry.note?.color))
            }
            if rows.allSatisfy({ $0.0 != nil }) { rows.sort { $0.1.rank < $1.1.rank } }
            return SportsTable.Group(name: node.name ?? league.name, rows: rows.map(\.1))
        }
        return SportsTable(league: league, columns: columns, groups: groups, emphasis: emphasis)
    }

    static func parseRankings(_ data: Data, league: SportsLeague = .collegeBasketball) throws -> SportsTable {
        let root = try JSONDecoder().decode(RankingsRoot.self, from: data)
        let polls = root.rankings?.elements ?? []
        guard let poll = polls.first(where: { ($0.name ?? "").contains("AP") }) ?? polls.first else {
            return SportsTable(league: league, columns: columns(league).columns, groups: [])
        }
        let rows = (poll.ranks?.elements ?? []).compactMap { rank -> SportsTable.Row? in
            guard let current = rank.current, let team = rank.team?.sportsTeam() else { return nil }
            let previous = rank.previous.map { $0 > 0 ? "\($0)" : "–" } ?? "–"
            return SportsTable.Row(rank: current, team: team,
                                   values: [rank.recordSummary ?? "–", rank.points?.value ?? "–", previous])
        }.sorted { $0.rank < $1.rank }
        return SportsTable(league: league, columns: columns(league).columns,
                           groups: [SportsTable.Group(name: poll.name ?? "AP Top 25", rows: rows)])
    }

    // MARK: Schedules

    static func parseSchedule(_ data: Data, league: SportsLeague) throws -> [SportsFixture] {
        let root = try JSONDecoder().decode(ScheduleRoot.self, from: data)
        return (root.events?.elements ?? []).compactMap { event in
            guard let eventID = event.id?.value,
                  let competition = event.competitions?.elements.first,
                  let kickoff = (competition.date ?? event.date).flatMap(SportsScoreboardClient.parseDate),
                  let competitors = competition.competitors?.elements,
                  let homeSide = competitors.first(where: { $0.homeAway == "home" }),
                  let awaySide = competitors.first(where: { $0.homeAway == "away" }),
                  let home = homeSide.team?.sportsTeam(), let away = awaySide.team?.sportsTeam() else { return nil }
            let type = competition.status?.type ?? event.status?.type
            let state = SportsScoreboardClient.state(name: type?.name, code: type?.state)
            let hasScore = state == .live || state == .finished
            let competitionName = event.league?.abbreviation ?? event.league?.shortName ?? event.league?.name
            return SportsFixture(id: "\(league.rawValue):\(eventID)", league: league, kickoff: kickoff, home: home, away: away,
                                 state: state, statusText: state == .scheduled ? nil : type?.shortDetail,
                                 homeScore: hasScore ? homeSide.score?.value : nil, awayScore: hasScore ? awaySide.score?.value : nil,
                                 venue: competition.venue?.fullName,
                                 competition: competitionName == league.name ? nil : competitionName)
        }
    }

    // MARK: Feed shapes

    private struct Summary: Decodable {
        var keyEvents: SportsLossyArray<Play>?
        var scoringPlays: SportsLossyArray<Play>?
        var plays: SportsLossyArray<Play>?
        var boxscore: Box?
        var leaders: SportsLossyArray<TeamLeaders>?
        var lastFiveGames: SportsLossyArray<LastFive>?
        var seasonseries: SportsLossyArray<Series>?
        var predictor: Predictor?
        var injuries: SportsLossyArray<TeamInjuries>?

        enum CodingKeys: String, CodingKey {
            case keyEvents, scoringPlays, plays, boxscore, leaders, lastFiveGames, seasonseries, predictor, injuries
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            keyEvents = c.sportsLossy(.keyEvents)
            scoringPlays = c.sportsLossy(.scoringPlays)
            plays = c.sportsLossy(.plays)
            boxscore = c.sportsLossy(.boxscore)
            leaders = c.sportsLossy(.leaders)
            lastFiveGames = c.sportsLossy(.lastFiveGames)
            seasonseries = c.sportsLossy(.seasonseries)
            predictor = c.sportsLossy(.predictor)
            injuries = c.sportsLossy(.injuries)
        }
    }

    private struct Ref: Decodable { var id: SportsFlexString? }

    private struct Play: Decodable {
        struct Kind: Decodable { var type: String?; var text: String? }
        struct Period: Decodable { var number: Int? }
        struct Clock: Decodable { var value: Double?; var displayValue: String? }
        struct Participant: Decodable { var athlete: Person? }
        var id: SportsFlexString?
        var type: Kind?
        var text: String?
        var shortText: String?
        var period: Period?
        var clock: Clock?
        var scoringPlay: Bool?
        var shootout: Bool?
        var team: Ref?
        var participants: SportsLossyArray<Participant>?
        var homeScore: SportsFlexString?
        var awayScore: SportsFlexString?
    }

    private struct Person: Decodable {
        struct Position: Decodable { var abbreviation: String? }
        var displayName: String?
        var shortName: String?
        var position: Position?
    }

    private struct Box: Decodable {
        struct Team: Decodable {
            var team: Ref?
            var homeAway: String?
            var statistics: SportsLossyArray<Stat>?
        }
        var teams: SportsLossyArray<Team>?
    }

    private struct Stat: Decodable {
        var name: String?
        var label: String?
        var displayValue: SportsFlexString?
        var value: SportsFlexString?
    }

    private struct TeamLeaders: Decodable {
        struct Category: Decodable {
            var name: String?
            var displayName: String?
            var leaders: SportsLossyArray<Entry>?
        }
        struct Entry: Decodable {
            var displayValue: String?
            var athlete: Person?
        }
        var team: Ref?
        var leaders: SportsLossyArray<Category>?
    }

    private struct LastFive: Decodable {
        struct Event: Decodable {
            struct Opponent: Decodable { var displayName: String?; var abbreviation: String? }
            var gameResult: String?
            var atVs: String?
            var score: String?
            var gameDate: String?
            var opponent: Opponent?
        }
        var team: Ref?
        var events: SportsLossyArray<Event>?
    }

    private struct Series: Decodable {
        var type: String?
        var summary: String?
        var events: SportsLossyArray<SeriesEvent>?
    }

    private struct SeriesEvent: Decodable {
        struct StatusType: Decodable { var completed: Bool? }
        struct Competitor: Decodable {
            var homeAway: String?
            var team: SportsFeedTeam?
            var score: SportsFlexString?
        }
        var id: SportsFlexString?
        var date: String?
        var status: String?
        var statusType: StatusType?
        var competitors: SportsLossyArray<Competitor>?
        var competitionName: String?
    }

    private struct Predictor: Decodable {
        struct Side: Decodable { var gameProjection: SportsFlexString? }
        var homeTeam: Side?
        var awayTeam: Side?
    }

    private struct TeamInjuries: Decodable {
        struct Injury: Decodable {
            var status: String?
            var athlete: Person?
        }
        var team: Ref?
        var injuries: SportsLossyArray<Injury>?
    }

    private struct StandingsNode: Decodable {
        struct Block: Decodable { var entries: SportsLossyArray<Entry>? }
        struct Entry: Decodable {
            struct Note: Decodable { var description: String?; var color: String? }
            var team: SportsFeedTeam?
            var athlete: SportsFeedAthlete?
            var note: Note?
            var stats: SportsLossyArray<Stat>?
        }
        var name: String?
        var children: SportsLossyArray<StandingsNode>?
        var standings: Block?
    }

    private struct RankingsRoot: Decodable {
        struct Poll: Decodable {
            var name: String?
            var ranks: SportsLossyArray<Rank>?
        }
        struct Rank: Decodable {
            var current: Int?
            var previous: Int?
            var points: SportsFlexString?
            var recordSummary: String?
            var team: SportsFeedTeam?
        }
        var rankings: SportsLossyArray<Poll>?
    }

    private struct ScheduleRoot: Decodable {
        struct Event: Decodable {
            struct League: Decodable { var name: String?; var abbreviation: String?; var shortName: String? }
            var id: SportsFlexString?
            var date: String?
            var league: League?
            var status: Status?
            var competitions: SportsLossyArray<Competition>?
        }
        struct Competition: Decodable {
            struct Competitor: Decodable {
                var homeAway: String?
                var team: SportsFeedTeam?
                var score: SportsFlexString?
            }
            struct Venue: Decodable { var fullName: String? }
            var date: String?
            var status: Status?
            var venue: Venue?
            var competitors: SportsLossyArray<Competitor>?
        }
        struct Status: Decodable {
            struct Kind: Decodable { var name: String?; var state: String?; var shortDetail: String? }
            var type: Kind?
        }
        var events: SportsLossyArray<Event>?
    }
}

// MARK: Lenient decoding

/// Text the feed sends as a string, a number, or `{"displayValue": …}`.
struct SportsFlexString: Decodable, Hashable, Sendable {
    var value: String?

    private enum Keys: String, CodingKey { case displayValue, value }

    init(_ value: String?) { self.value = value }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let text = try? single.decode(String.self) { value = text; return }
            if let number = try? single.decode(Double.self) { value = Self.format(number); return }
            if let flag = try? single.decode(Bool.self) { value = String(flag); return }
        }
        if let keyed = try? decoder.container(keyedBy: Keys.self) {
            if let text = try? keyed.decode(String.self, forKey: .displayValue) { value = text; return }
            if let number = try? keyed.decode(Double.self, forKey: .value) { value = Self.format(number); return }
        }
        value = nil
    }

    static func format(_ number: Double) -> String {
        number == number.rounded() && abs(number) < 1e12 ? String(Int(number)) : String(number)
    }
}

/// An array whose unreadable elements are skipped.
struct SportsLossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                out.append(element)
            } else {
                _ = try? container.decode(Skip.self)
            }
        }
        elements = out
    }
}

extension KeyedDecodingContainer {
    /// The value, or nil when it is missing or not the expected shape.
    func sportsLossy<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

/// A team as standings, rankings, schedules and past meetings send it.
struct SportsFeedTeam: Decodable {
    struct Logo: Decodable { var href: String? }
    var id: SportsFlexString?
    var displayName: String?
    var shortDisplayName: String?
    var name: String?
    var nickname: String?
    var abbreviation: String?
    var location: String?
    var color: String?
    var alternateColor: String?
    var logo: String?
    var logos: SportsLossyArray<Logo>?

    func sportsTeam() -> SportsTeam? {
        let full = displayName ?? [location, name].compactMap { $0 }.joined(separator: " ")
        guard !full.isEmpty else { return nil }
        let short = shortDisplayName ?? location ?? full
        return SportsTeam(id: id?.value ?? full, name: full, shortName: short,
                          abbreviation: abbreviation ?? String(full.prefix(3)).uppercased(), location: location,
                          colorHex: color, alternateColorHex: alternateColor,
                          logoURL: logo ?? logos?.elements.first?.href)
    }
}

/// A Formula 1 driver in the standings, shown with their country's flag.
struct SportsFeedAthlete: Decodable {
    struct Flag: Decodable { var href: String? }
    var id: SportsFlexString?
    var displayName: String?
    var shortName: String?
    var abbreviation: String?
    var flag: Flag?

    func sportsTeam() -> SportsTeam? {
        guard let name = displayName ?? shortName else { return nil }
        return SportsTeam(id: "driver:\(id?.value ?? name)", name: name, shortName: shortName ?? name,
                          abbreviation: abbreviation ?? String(name.prefix(3)).uppercased(),
                          colorHex: "2a3340", logoURL: flag?.href)
    }
}
#endif
