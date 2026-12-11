#if os(tvOS)
import Foundation

/// What a game's page shows besides its channels: the Match Centre
/// (timeline, team stats, top performers) and Form & H2H (each side's last
/// five, past meetings, ESPN's predictor and injuries). One ESPN `summary`
/// request fills all of it.
struct SportsMatchDetails: Codable, Hashable, Sendable {
    /// Goals, cards and substitutions (football) or scoring plays, newest first.
    var plays: [SportsPlay] = []
    var stats: [SportsStatLine] = []
    var leaders: [SportsLeader] = []
    var form: [SportsTeamForm] = []
    /// Earlier meetings of the two teams, newest first.
    var meetings: [SportsMeeting] = []
    /// "BOU leads series 3-2".
    var seriesSummary: String?
    /// ESPN's matchup predictor, 0–100 (North American leagues only).
    var homeWinChance: Double?
    var awayWinChance: Double?
    var injuries: [SportsInjury] = []

    var hasMatchCentre: Bool { !plays.isEmpty || !stats.isEmpty || !leaders.isEmpty }
    var hasForm: Bool { !form.isEmpty || !meetings.isEmpty || homeWinChance != nil || !injuries.isEmpty }
}

struct SportsPlay: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case goal, yellowCard, redCard, substitution, score }

    var id: String
    var kind: Kind
    /// "61'", "Q3 4:12".
    var clock: String
    var teamID: String?
    /// The scorer, the player booked, "Trossard on for Martinelli", or the play.
    var title: String
    /// "Assist: Martin Ødegaard", "Yellow card".
    var detail: String?
    /// The score after it, home first ("2–1").
    var score: String?
}

/// One team stat, home and away ("Possession 58% · 42%").
struct SportsStatLine: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var home: String
    var away: String
    /// The home side's part of the bar, 0–1.
    var homeShare: Double
}

struct SportsLeader: Codable, Hashable, Sendable {
    var teamID: String?
    /// "Points", "Total Shots".
    var category: String
    var name: String
    var value: String
}

struct SportsTeamForm: Codable, Hashable, Sendable {
    var teamID: String
    /// Oldest first, so the newest is on the right.
    var games: [SportsFormGame]
}

struct SportsFormGame: Codable, Hashable, Sendable {
    /// "W", "D" or "L".
    var result: String
    var opponent: String
    var opponentAbbreviation: String
    /// "v" (home) or "@" (away).
    var venue: String
    /// "2-1", the team's score first.
    var score: String?
    var date: Date?
}

struct SportsMeeting: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var date: Date?
    var home: SportsTeam
    var away: SportsTeam
    var homeScore: String?
    var awayScore: String?
    var competition: String?

    /// The id of the side that won, nil for a draw.
    var winnerID: String? {
        guard let h = homeScore.flatMap(Double.init), let a = awayScore.flatMap(Double.init), h != a else { return nil }
        return h > a ? home.id : away.id
    }
}

struct SportsInjury: Codable, Hashable, Sendable {
    var teamID: String
    var name: String
    /// "Out", "Day-To-Day", "Questionable".
    var status: String
    var position: String?
}

/// A league table (or, for college basketball, the AP Top 25). North
/// American leagues come as their conferences; Formula 1 as the drivers'
/// and constructors' standings.
struct SportsTable: Codable, Hashable, Sendable {
    struct Column: Codable, Hashable, Sendable {
        /// The stat's name in the feed ("gamesPlayed").
        var key: String
        /// "P", "GD", "PCT".
        var label: String
    }

    struct Group: Codable, Hashable, Sendable, Identifiable {
        var id: String { name }
        var name: String
        var rows: [Row]
    }

    struct Row: Codable, Hashable, Sendable, Identifiable {
        var id: String { team.id }
        var rank: Int
        var team: SportsTeam
        /// One per column, "–" when the feed has none.
        var values: [String]
        /// "Champions League", "Relegation".
        var note: String?
        var noteColorHex: String?
    }

    var league: SportsLeague
    var columns: [Column]
    var groups: [Group]
    /// The column in bold (points), if any.
    var emphasis: Int?
    /// Only the top of the table (TheSportsDB's free key).
    var isPartial = false

    func row(teamID: String) -> Row? {
        groups.lazy.flatMap(\.rows).first { $0.team.id == teamID }
    }

    /// The feed's stat for a team ("points"), by column key.
    func value(_ key: String, in row: Row) -> String? {
        guard let index = columns.firstIndex(where: { $0.key == key }), index < row.values.count else { return nil }
        let value = row.values[index]
        return value == "–" ? nil : value
    }
}

/// A team's season: games to come and the latest results.
struct SportsTeamSchedule: Codable, Hashable, Sendable {
    var upcoming: [SportsFixture]
    /// Newest first.
    var results: [SportsFixture]
}

/// A team the viewer follows.
struct SportsFavourite: Codable, Hashable, Sendable, Identifiable {
    var league: SportsLeague
    var team: SportsTeam

    var id: String { "\(league.rawValue):\(team.id)" }

    /// Whether the team plays in `fixture`. A football club keeps its ESPN
    /// id in every competition, so following it in the league also stars
    /// its Champions League games.
    func plays(in fixture: SportsFixture) -> Bool {
        guard fixture.race == nil else { return false }
        guard fixture.league == league || (fixture.league.isFootball && league.isFootball) else { return false }
        return fixture.home.id == team.id || fixture.away.id == team.id
    }
}

extension SportsLeague {
    /// European football: one ESPN id per club across its competitions.
    var isFootball: Bool { espnPath.hasPrefix("soccer/") }

    /// The id of the event in ESPN, from `league:eventID`.
    static func eventID(of fixtureID: String) -> String {
        fixtureID.split(separator: ":", maxSplits: 1).last.map(String.init) ?? fixtureID
    }
}

extension SportsFixture {
    /// "W", "D" or "L" for `teamID`, once it has finished.
    func result(for teamID: String) -> String? {
        guard state == .finished, let h = homeScore.flatMap(Double.init), let a = awayScore.flatMap(Double.init) else { return nil }
        let mine = home.id == teamID ? h : a
        let theirs = home.id == teamID ? a : h
        return mine > theirs ? "W" : (mine < theirs ? "L" : "D")
    }

    /// The other side, from `teamID`'s point of view.
    func opponent(of teamID: String) -> SportsTeam { home.id == teamID ? away : home }
}
#endif
