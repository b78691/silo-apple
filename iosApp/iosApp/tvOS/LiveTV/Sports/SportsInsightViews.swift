#if os(tvOS)
import SwiftUI

// MARK: Small pieces

/// W / D / L squares, oldest first.
struct SportsFormDots: View {
    var results: [String]
    var size: CGFloat = 30

    var body: some View {
        HStack(spacing: size * 0.2) {
            ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                Text(verbatim: result)
                    .font(.liveTV(size * 0.5, .heavy))
                    .foregroundStyle(Color(liveTVHex: "0B0D12"))
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Self.color(result)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: results.joined(separator: " ")))
    }

    static func color(_ result: String) -> Color {
        switch result {
        case "W": return LiveTVTokens.Color.activeText
        case "L": return LiveTVTokens.Color.destructiveText
        default: return Color(liveTVHex: "9AA3AD")
        }
    }
}

/// A two-sided bar in the teams' colours.
struct SportsShareBar: View {
    var share: Double
    var home: Color
    var away: Color
    var width: CGFloat
    var height: CGFloat = 10

    var body: some View {
        let homeWidth = max(0, min(1, share)) * (width - 3)
        HStack(spacing: 3) {
            Capsule().fill(home).frame(width: homeWidth)
            Capsule().fill(away)
        }
        .frame(width: width, height: height)
    }
}

/// The ★ on a followed team's game.
struct SportsStar: View {
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: "star.fill")
            .font(.system(size: size * 0.8, weight: .bold))
            .foregroundStyle(LiveTVTokens.Color.warning)
            .accessibilityLabel(Text(LiveTVText.string("livetv.sports.following", "Following")))
    }
}

/// Loading, failed or empty, in a tab's space.
struct SportsInsightPlaceholder: View {
    var loading: Bool
    var failed: Bool
    var empty: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if loading {
                ProgressView().tint(.white)
            } else {
                Text(failed ? LiveTVText.string("livetv.sports.unavailable",
                                                "Not available right now. Sports data is paused for a few minutes; it comes back by itself.")
                     : empty)
                    .font(.liveTV(22)).opacity(0.7).lineSpacing(6)
                    .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Hide scores is on: the tab stays covered until the viewer asks.
struct SportsSpoilerCover: View {
    var onReveal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "eye.slash").font(.system(size: 40, weight: .semibold)).opacity(0.7)
            Text(LiveTVText.string("livetv.sports.spoilerTitle", "Scores are hidden"))
                .font(.liveTV(32, .bold))
            Text(LiveTVText.string("livetv.sports.spoilerBody", "This tab shows goals, results and stats. Hide scores is on in Settings."))
                .font(.liveTV(22)).opacity(0.7)
            Button(action: onReveal) {
                LiveTVPillLabel(systemImage: "eye", title: LiveTVText.string("livetv.sports.reveal", "Show for this game"),
                                height: 60, font: .liveTV(22, .semibold))
            }
            .buttonStyle(LiveTVFocusStyle(background: LiveTVTheme.shared.surface(0.14), foreground: .white))
        }
        .padding(.top, 40)
    }
}

/// 1st, 2nd, 3rd.
enum SportsOrdinal {
    static func string(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        formatter.locale = AppLanguage.formattingLocale
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

extension SportsTable {
    /// "3rd · 28 pts", "16-8", "#5 · 10-0" for a team's line under its name.
    func standingLine(teamID: String) -> String? {
        guard let row = row(teamID: teamID) else { return nil }
        if league.isFootball {
            let points = value("points", in: row) ?? "0"
            return LiveTVText.string("livetv.sports.standingFootball", "\(SportsOrdinal.string(row.rank)) · \(points) pts")
        }
        switch league {
        case .collegeBasketball, .collegeFootball:
            return ["#\(row.rank)", value("record", in: row)].compactMap { $0 }.joined(separator: " · ")
        case .formula1:
            return LiveTVText.string("livetv.sports.standingF1", "\(SportsOrdinal.string(row.rank)) · \(value("championshipPts", in: row) ?? "0") pts")
        case .nhl:
            let record = [value("wins", in: row), value("losses", in: row), value("otLosses", in: row)].compactMap { $0 }
            return record.joined(separator: "-")
        default:
            let record = [value("wins", in: row), value("losses", in: row)].compactMap { $0 }
            let ties = value("ties", in: row).flatMap { $0 == "0" ? nil : $0 }
            return (record + [ties].compactMap { $0 }).joined(separator: "-")
        }
    }
}

// MARK: Tabs

enum SportsMatchTab: Hashable, CaseIterable {
    case watch, centre, form, table
}

// MARK: Match Centre

/// Timeline on the left (newest first), team stats and top performers on
/// the right.
struct SportsMatchCentrePane: View {
    var fixture: SportsFixture
    var details: SportsMatchDetails?
    var loading: Bool
    var failed: Bool

    private let theme = LiveTVTheme.shared

    var body: some View {
        if let details, details.hasMatchCentre {
            HStack(alignment: .top, spacing: 40) {
                timeline(details).frame(width: 470, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 22) {
                    if !details.stats.isEmpty { stats(details) }
                    if !details.leaders.isEmpty { leaders(details) }
                }
                .frame(width: 440, alignment: .topLeading)
            }
        } else {
            SportsInsightPlaceholder(loading: loading && details == nil, failed: failed && details == nil,
                                     empty: fixture.state == .scheduled
                                         ? LiveTVText.string("livetv.sports.centreBefore", "The Match Centre fills in from kick-off.")
                                         : LiveTVText.string("livetv.sports.centreNone", "No match details for this game."))
        }
    }

    private func team(_ id: String?) -> SportsTeam? {
        guard let id else { return nil }
        return fixture.home.id == id ? fixture.home : (fixture.away.id == id ? fixture.away : nil)
    }

    private func timeline(_ details: SportsMatchDetails) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LiveTVText.string("livetv.sports.timeline", "TIMELINE"))
                .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
            if details.plays.isEmpty {
                Text(LiveTVText.string("livetv.sports.noPlays", "Nothing yet.")).font(.liveTV(20)).opacity(0.6)
            }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(details.plays) { play in
                        // Focusable so the list scrolls with the remote.
                        Button {} label: { playRow(play) }
                            .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: .white, focusedScale: 1.02, cornerRadius: 14))
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 10)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -10)
            .frame(height: 700)
            .focusSection()
        }
    }

    private func playRow(_ play: SportsPlay) -> some View {
        let side = team(play.teamID)
        let isGoal = play.kind == .goal || play.kind == .score
        return HStack(spacing: 14) {
            Text(verbatim: play.clock).font(.liveTV(20, .bold).monospacedDigit()).opacity(0.8)
                .frame(width: fixture.league.isFootball ? 56 : 92, alignment: .leading)
                .lineLimit(1).minimumScaleFactor(0.7)
            icon(play.kind).frame(width: 30)
            if let side { SportsCrest(team: side, size: 34) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: play.title).font(.liveTV(isGoal ? 22 : 20, .semibold)).lineLimit(2)
                let sub = [play.detail, play.score].compactMap { $0 }.joined(separator: " · ")
                if !sub.isEmpty { Text(verbatim: sub).font(.liveTV(16)).opacity(0.68).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isGoal ? 14 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isGoal, let side {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [side.color.opacity(0.42), theme.surface(0.04)], startPoint: .leading, endPoint: .trailing))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func icon(_ kind: SportsPlay.Kind) -> some View {
        switch kind {
        case .goal: Image(systemName: "soccerball").font(.system(size: 22, weight: .semibold))
        case .score: Image(systemName: "plus.circle.fill").font(.system(size: 20, weight: .semibold)).opacity(0.85)
        case .yellowCard: RoundedRectangle(cornerRadius: 3).fill(LiveTVTokens.Color.warning).frame(width: 17, height: 23)
        case .redCard: RoundedRectangle(cornerRadius: 3).fill(LiveTVTokens.Color.live).frame(width: 17, height: 23)
        case .substitution: Image(systemName: "arrow.left.arrow.right").font(.system(size: 19, weight: .bold)).opacity(0.8)
        }
    }

    private func stats(_ details: SportsMatchDetails) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text(LiveTVText.string("livetv.sports.teamStats", "TEAM STATS"))
                    .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                Spacer()
                SportsCrest(team: fixture.home, size: 30)
                SportsCrest(team: fixture.away, size: 30)
            }
            // Seven bars and four performers fit above the bottom of the screen.
            ForEach(details.stats.prefix(7)) { line in
                VStack(spacing: 8) {
                    HStack {
                        Text(verbatim: line.home).font(.liveTV(22, .bold).monospacedDigit()).frame(width: 90, alignment: .leading)
                        Text(verbatim: line.label).font(.liveTV(18)).opacity(0.75).frame(maxWidth: .infinity).lineLimit(1)
                        Text(verbatim: line.away).font(.liveTV(22, .bold).monospacedDigit()).frame(width: 90, alignment: .trailing)
                    }
                    SportsShareBar(share: line.homeShare, home: fixture.home.color, away: fixture.away.color, width: 440)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func leaders(_ details: SportsMatchDetails) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LiveTVText.string("livetv.sports.topPerformers", "TOP PERFORMERS"))
                .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
            ForEach(Array(details.leaders.prefix(4).enumerated()), id: \.offset) { _, leader in
                HStack(spacing: 12) {
                    if let side = team(leader.teamID) { SportsCrest(team: side, size: 26) }
                    Text(verbatim: leader.name).font(.liveTV(19, .semibold)).lineLimit(1)
                    Text(verbatim: "\(leader.category) \(leader.value)").font(.liveTV(17)).opacity(0.68).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.surface(0.06)))
    }
}

// MARK: Form & H2H

/// Each side's last five with its place in the table, past meetings, and
/// for North American leagues ESPN's win chance and the injury report.
struct SportsFormPane: View {
    var fixture: SportsFixture
    var details: SportsMatchDetails?
    var table: SportsTable?
    var loading: Bool
    var failed: Bool

    private let theme = LiveTVTheme.shared

    var body: some View {
        if let details, details.hasForm {
            VStack(alignment: .leading, spacing: 0) {
                if !details.form.isEmpty {
                    label(LiveTVText.string("livetv.sports.formLabel", "FORM · LAST 5, NEWEST RIGHT"))
                    VStack(spacing: 12) {
                        ForEach([fixture.home, fixture.away], id: \.id) { team in
                            if let form = details.form.first(where: { $0.teamID == team.id }) { formCard(team, form) }
                        }
                    }
                    .padding(.top, 14)
                }
                if let home = details.homeWinChance, let away = details.awayWinChance {
                    predictor(home: home, away: away).padding(.top, 28)
                }
                if !details.meetings.isEmpty {
                    meetings(details).padding(.top, 28)
                }
                if !details.injuries.isEmpty {
                    injuries(details).padding(.top, 28)
                }
            }
        } else {
            SportsInsightPlaceholder(loading: loading && details == nil, failed: failed && details == nil,
                                     empty: LiveTVText.string("livetv.sports.formNone", "No form or head-to-head for this game."))
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
    }

    private func formCard(_ team: SportsTeam, _ form: SportsTeamForm) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                SportsCrest(team: team, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: team.shortName).font(.liveTV(25, .bold)).lineLimit(1)
                    if let line = table?.standingLine(teamID: team.id) {
                        Text(verbatim: line).font(.liveTV(17)).opacity(0.65)
                    }
                }
                Spacer(minLength: 12)
                SportsFormDots(results: form.games.map(\.result))
            }
            Text(verbatim: form.games.map { "\($0.venue) \($0.opponentAbbreviation.isEmpty ? $0.opponent : $0.opponentAbbreviation)" }
                .joined(separator: " · "))
                .font(.liveTV(16)).opacity(0.6).lineLimit(1)
                .padding(.leading, 70)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.surface(0.06)))
    }

    private func predictor(home: Double, away: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            label(LiveTVText.string("livetv.sports.predictor", "ESPN WIN CHANCE"))
            HStack {
                SportsCrest(team: fixture.home, size: 30)
                Text(verbatim: "\(Int(home.rounded()))%").font(.liveTV(24, .bold).monospacedDigit())
                Spacer()
                Text(verbatim: "\(Int(away.rounded()))%").font(.liveTV(24, .bold).monospacedDigit())
                SportsCrest(team: fixture.away, size: 30)
            }
            SportsShareBar(share: home / max(home + away, 1), home: fixture.home.color, away: fixture.away.color, width: 920, height: 12)
        }
    }

    private func meetings(_ details: SportsMatchDetails) -> some View {
        let homeWins = details.meetings.filter { $0.winnerID == fixture.home.id }.count
        let awayWins = details.meetings.filter { $0.winnerID == fixture.away.id }.count
        let draws = details.meetings.filter { $0.winnerID == nil }.count
        let total = max(homeWins + awayWins + draws, 1)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                label(LiveTVText.string("livetv.sports.h2h", "HEAD TO HEAD"))
                Spacer()
                Text(LiveTVText.string("livetv.sports.h2hSummary",
                                       "\(fixture.home.shortName) \(homeWins) · Draws \(draws) · \(fixture.away.shortName) \(awayWins)"))
                    .font(.liveTV(19, .semibold)).opacity(0.85)
            }
            HStack(spacing: 3) {
                Capsule().fill(fixture.home.color).frame(width: 914 * CGFloat(homeWins) / CGFloat(total))
                Capsule().fill(Color(liveTVHex: "9AA3AD")).frame(width: 914 * CGFloat(draws) / CGFloat(total))
                Capsule().fill(fixture.away.color)
            }
            .frame(width: 920, height: 10)
            VStack(spacing: 4) {
                // With the predictor or injuries (North America) four
                // meetings fit; football has room for five.
                ForEach(details.meetings.prefix(details.homeWinChance == nil && details.injuries.isEmpty ? 5 : 4)) { meeting in
                    HStack(spacing: 16) {
                        Text(verbatim: meeting.date.map { $0.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits)
                            .locale(AppLanguage.formattingLocale)) } ?? "")
                            .font(.liveTV(18).monospacedDigit()).opacity(0.65).frame(width: 140, alignment: .leading)
                        HStack(spacing: 10) {
                            Text(verbatim: meeting.home.shortName).font(.liveTV(20, .semibold)).lineLimit(1)
                            SportsCrest(team: meeting.home, size: 30)
                        }
                        .frame(width: 250, alignment: .trailing)
                        Text(verbatim: "\(meeting.homeScore ?? "–")–\(meeting.awayScore ?? "–")")
                            .font(.liveTV(22, .bold).monospacedDigit()).frame(width: 80)
                        HStack(spacing: 10) {
                            SportsCrest(team: meeting.away, size: 30)
                            Text(verbatim: meeting.away.shortName).font(.liveTV(20, .semibold)).lineLimit(1)
                        }
                        .frame(width: 250, alignment: .leading)
                        Text(verbatim: meeting.competition ?? "").font(.liveTV(15)).opacity(0.55).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 50)
                    .accessibilityElement(children: .combine)
                }
            }
            if let summary = details.seriesSummary {
                Text(verbatim: summary).font(.liveTV(16)).opacity(0.55)
            }
        }
    }

    private func injuries(_ details: SportsMatchDetails) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            label(LiveTVText.string("livetv.sports.injuries", "INJURIES"))
            ForEach([fixture.home, fixture.away], id: \.id) { team in
                let list = Array(details.injuries.filter { $0.teamID == team.id }.prefix(4))
                if !list.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        SportsCrest(team: team, size: 28)
                        Text(verbatim: list.map { "\($0.name)\($0.position.map { " (\($0))" } ?? "") \($0.status)" }
                            .joined(separator: " · "))
                            .font(.liveTV(18)).opacity(0.8).lineLimit(1)
                    }
                }
            }
        }
    }
}

// MARK: Table

/// A league table's rows: zone stripe, place, crest and name (★ when
/// followed), then the league's columns. Select opens the team.
struct SportsTableList: View {
    var table: SportsTable
    /// Rows drawn brighter (the two teams of a game).
    var highlighted: Set<String> = []
    var width: CGFloat
    var columnWidth: CGFloat = 62
    var showGroupNames = true
    var onSelect: (SportsTable.Row) -> Void
    var onFocus: (SportsTable.Row) -> Void = { _ in }

    private let center = SportsCenter.shared
    private let theme = LiveTVTheme.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(table.groups) { group in
                VStack(alignment: .leading, spacing: 4) {
                    if showGroupNames && table.groups.count > 1 {
                        Text(verbatim: group.name.uppercased()).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                            .padding(.leading, 20).padding(.bottom, 6)
                    }
                    header
                    ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                        RowButton(row: row, index: index, table: table, width: width, columnWidth: columnWidth,
                                  highlighted: highlighted.contains(row.team.id),
                                  following: center.isFollowing(row.team, in: table.league),
                                  team: center.enriched(row.team), onSelect: onSelect, onFocus: onFocus)
                    }
                }
            }
            if table.isPartial {
                Text(LiveTVText.string("livetv.sports.partialTable",
                                       "The top of the table only, from TheSportsDB while ESPN is unavailable."))
                    .font(.liveTV(16)).opacity(0.55).padding(.leading, 20)
            }
            if !legend.isEmpty {
                HStack(spacing: 24) {
                    ForEach(Array(legend.enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(liveTVHex: entry.1)).frame(width: 12, height: 12)
                            Text(verbatim: entry.0).font(.liveTV(15)).opacity(0.7)
                        }
                    }
                }
                .padding(.leading, 20)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    /// The zones the table marks (Champions League, Relegation), once each.
    private var legend: [(String, String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for row in table.groups.flatMap(\.rows) {
            guard let note = row.note, let color = row.noteColorHex, seen.insert(note).inserted else { continue }
            out.append((note, color))
        }
        return out
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(verbatim: "#").frame(width: 52, alignment: .leading)
            Text(LiveTVText.string("livetv.sports.tableTeam", "TEAM")).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(table.columns.enumerated()), id: \.offset) { _, column in
                Text(verbatim: column.label).frame(width: columnWidth, alignment: .trailing)
            }
        }
        .font(.liveTV(15, .bold)).tracking(1.2).opacity(0.6)
        .padding(.horizontal, 20)
        .frame(height: 34)
    }

    private struct RowButton: View {
        var row: SportsTable.Row
        var index: Int
        var table: SportsTable
        var width: CGFloat
        var columnWidth: CGFloat
        var highlighted: Bool
        var following: Bool
        var team: SportsTeam
        var onSelect: (SportsTable.Row) -> Void
        var onFocus: (SportsTable.Row) -> Void

        @FocusState private var focused: Bool
        private let theme = LiveTVTheme.shared

        var body: some View {
            Button { onSelect(row) } label: {
                HStack(spacing: 0) {
                    Text(verbatim: "\(row.rank)").font(.liveTV(20, .bold).monospacedDigit()).frame(width: 52, alignment: .leading)
                    HStack(spacing: 12) {
                        SportsCrest(team: team, size: 30)
                        Text(verbatim: team.shortName).font(.liveTV(20, .semibold)).lineLimit(1)
                        if following { SportsStar(size: 18) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(row.values.enumerated()), id: \.offset) { column, value in
                        Text(verbatim: value)
                            .font(.liveTV(19, column == table.emphasis ? .bold : .regular).monospacedDigit())
                            .opacity(column == table.emphasis ? 1 : 0.8)
                            .frame(width: columnWidth, alignment: .trailing)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 20)
                .frame(height: 46)
                .overlay(alignment: .leading) {
                    if let hex = row.noteColorHex {
                        RoundedRectangle(cornerRadius: 2).fill(Color(liveTVHex: hex)).frame(width: 4, height: 30)
                    }
                }
            }
            .buttonStyle(LiveTVFocusStyle(background: background, foreground: .white, focusedScale: 1.02, cornerRadius: 10))
            .focused($focused)
            .onChange(of: focused) { _, now in if now { onFocus(row) } }
            .accessibilityElement(children: .combine)
        }

        private var background: Color {
            if highlighted { return LiveTVTokens.Color.warning.opacity(0.14) }
            if following { return LiveTVTokens.Color.warning.opacity(0.08) }
            return index.isMultiple(of: 2) ? theme.surface(0.035) : .clear
        }
    }
}
#endif
