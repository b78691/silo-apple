#if os(tvOS)
import SwiftUI

/// A league's table, full screen: the league row on top, the table on the
/// left (two conferences side by side), and the team under focus on the
/// right with its next game this week, Follow and its team page. Also how
/// a team is added to My Teams.
///
/// The table is asked for when a league is shown and kept six hours (or
/// until a game in it finishes); moving through the rows asks for nothing.
struct SportsTableScreen: View {
    var initialLeague: SportsLeague
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onMultiview: ([LiveTVChannel]) -> Void
    var onClose: () -> Void

    private let center = SportsCenter.shared
    private let insights = SportsInsights.shared
    private let theme = LiveTVTheme.shared
    @State private var league: SportsLeague = .premierLeague
    @State private var focusedRow: SportsTable.Row?
    @State private var teamPage: SportsFavourite?
    @State private var pendingWatch: (channel: LiveTVChannel, lineup: [LiveTVChannel])?
    @State private var pendingMultiview: [LiveTVChannel]?
    @State private var didAppear = false
    @FocusState private var pillFocus: SportsLeague?

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            if let team = focusedTeam {
                RadialGradient(colors: [team.color.opacity(0.24), .clear], center: UnitPoint(x: 0.85, y: 0.1),
                               startRadius: 0, endRadius: 700)
                    .animation(LiveTVTokens.ease(LiveTVTokens.glowDuration), value: team.id)
            }
            VStack(alignment: .leading, spacing: 0) {
                header
                HStack(alignment: .top, spacing: 52) {
                    ScrollView(.vertical, showsIndicators: false) {
                        content
                            .padding(.vertical, 20)
                            .padding(.horizontal, 16)
                    }
                    .scrollClipDisabled()
                    .padding(.horizontal, -16)
                    .frame(width: 1120, height: 900, alignment: .top)
                    .focusSection()
                    sidePanel.frame(width: 572)
                }
                .padding(.top, 24)
            }
            .padding(.horizontal, LiveTVTokens.Guide.pageMargin)
            .padding(.top, 58)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onAppear {
            if !didAppear {
                league = initialLeague
                didAppear = true
                // Start on the league's pill, not the Back button.
                pillFocus = initialLeague
            }
        }
        .task(id: league) {
            focusedRow = nil
            await insights.loadTable(league)
        }
        .onExitCommand { onClose() }
        .fullScreenCover(item: $teamPage, onDismiss: playPending) { team in
            SportsTeamView(team: team,
                           onWatch: { channel, lineup in pendingWatch = (channel, lineup); teamPage = nil },
                           onMultiview: { channels in pendingMultiview = channels; teamPage = nil },
                           onClose: { teamPage = nil })
        }
    }

    private func playPending() {
        if let pending = pendingWatch {
            pendingWatch = nil
            onWatch(pending.channel, pending.lineup)
        } else if let channels = pendingMultiview {
            pendingMultiview = nil
            onMultiview(channels)
        }
    }

    private var table: SportsTable? { insights.table(league) }

    private var focusedTeam: SportsTeam? {
        (focusedRow ?? table?.groups.first?.rows.first).map { center.enriched($0.team) }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 22) {
            Button(action: onClose) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .bold))
                    Text(LiveTVText.string("livetv.sports.title", "Sports")).font(.liveTV(20, .medium))
                }
                .padding(.horizontal, 18)
                .frame(height: 44)
            }
            .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: LiveTVTokens.Color.white(0.72)))
            Text(league == .collegeBasketball
                 ? LiveTVText.string("livetv.sports.apTop25", "AP Top 25")
                 : LiveTVText.string("livetv.sports.tableTitle", "\(league.name) table"))
                .font(.liveTV(46, .bold)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.7)
            if insights.isLoading(SportsInsights.tableKey(league)) {
                ProgressView().tint(.white).scaleEffect(0.8)
            }
            Spacer(minLength: 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(SportsLeague.allCases.filter { $0.hasTable && ($0 == league || !center.hiddenLeagues.contains($0)) }) { value in
                        let selected = value == league
                        Button { league = value } label: {
                            Text(value.name).font(.liveTV(20, selected ? .semibold : .medium))
                                .padding(.horizontal, 22).frame(height: 50)
                        }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(selected ? 0.16 : 0.06), foreground: .white))
                        .focused($pillFocus, equals: value)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(14)
            }
            .padding(-14)
            .frame(width: 820)
            .focusSection()
        }
        .focusSection()
    }

    // MARK: Table

    @ViewBuilder
    private var content: some View {
        let key = SportsInsights.tableKey(league)
        if let table, !table.groups.isEmpty {
            // Two conferences side by side while their columns leave room
            // for the names (NBA); more columns (NFL, NHL) stack them.
            if table.groups.count == 2 && table.columns.count <= 5 {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(table.groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: group.name.uppercased()).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                                .padding(.leading, 20)
                            SportsTableList(table: SportsTable(league: table.league, columns: table.columns, groups: [group],
                                                               emphasis: table.emphasis, isPartial: table.isPartial),
                                            width: 536, columnWidth: 56,
                                            onSelect: open, onFocus: { focusedRow = $0 })
                        }
                        .focusSection()
                    }
                }
            } else {
                SportsTableList(table: table, width: 1120, columnWidth: 70, onSelect: open, onFocus: { focusedRow = $0 })
            }
        } else {
            SportsInsightPlaceholder(loading: insights.isLoading(key) || !insights.hasFailed(key),
                                     failed: insights.hasFailed(key),
                                     empty: LiveTVText.string("livetv.sports.tableNone", "No table for this competition."))
        }
    }

    private func open(_ row: SportsTable.Row) {
        guard SportsTeamView.canOpen(row.team, league: league) else { return }
        teamPage = SportsFavourite(league: league, team: center.enriched(row.team))
    }

    // MARK: Side panel

    @ViewBuilder
    private var sidePanel: some View {
        if let team = focusedTeam, let table {
            let favourite = SportsFavourite(league: league, team: team)
            let following = center.isFollowing(team, in: league)
            let next = center.nextGame(for: favourite)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 22) {
                    SportsCrest(team: team, size: 96, ringed: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: team.name).font(.liveTV(34, .bold)).lineLimit(2).minimumScaleFactor(0.7)
                        if let line = table.standingLine(teamID: team.id) {
                            Text(verbatim: line).font(.liveTV(20)).opacity(0.7)
                        }
                    }
                }
                if !center.hideScores, let results = insights.schedule(favourite)?.results.prefix(5), !results.isEmpty {
                    Text(LiveTVText.string("livetv.sports.form", "FORM")).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                    SportsFormDots(results: results.reversed().compactMap { $0.result(for: team.id) })
                }
                if !league.isMotorsport {
                    Text(LiveTVText.string("livetv.sports.nextGame", "NEXT GAME")).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                    if let next {
                        let opponent = next.opponent(of: team.id)
                        Text(verbatim: "\(next.isLive ? LiveTVText.live : SportsFormat.kickoff(next.kickoff, now: center.now)) · \(next.home.id == team.id ? "v" : "@") \(opponent.shortName)")
                            .font(.liveTV(26, .bold)).lineLimit(1)
                        if let best = center.bestGroup(for: next) {
                            HStack(spacing: 10) {
                                SportsCountryChip(country: best.country, size: 13)
                                Text(verbatim: best.name).font(.liveTV(20)).lineLimit(1)
                                let more = center.channelGroups(for: next).count - 1
                                if more > 0 {
                                    Text(LiveTVText.string("livetv.sports.moreChannels", "+\(more) channels")).font(.liveTV(18)).opacity(0.6)
                                }
                            }
                            .opacity(0.85)
                        } else {
                            Text(LiveTVText.string("livetv.sports.notInGuide", "Not in your guide yet")).font(.liveTV(20)).opacity(0.55)
                        }
                    } else {
                        Text(LiveTVText.string("livetv.sports.noGameThisWeek", "No game this week")).font(.liveTV(22)).opacity(0.6)
                    }
                }
                HStack(spacing: 14) {
                    if !league.isMotorsport {
                        Button { center.toggleFollow(team, in: league) } label: {
                            LiveTVPillLabel(systemImage: following ? "star.fill" : "star",
                                            title: following ? LiveTVText.string("livetv.sports.followingShort", "Following")
                                                : LiveTVText.string("livetv.sports.follow", "Follow"),
                                            height: 60, font: .liveTV(22, .semibold))
                        }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                    }
                    if SportsTeamView.canOpen(team, league: league) {
                        Button { teamPage = favourite } label: {
                            LiveTVPillLabel(systemImage: nil, title: LiveTVText.string("livetv.sports.teamPage", "Team page ›"),
                                            height: 60, font: .liveTV(22, .semibold))
                        }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                    }
                }
                .padding(.top, 10)
                .focusSection()
                Text(LiveTVText.string("livetv.sports.tableHint", "Select a team to see its fixtures and results. Followed teams appear in My Teams."))
                    .font(.liveTV(17)).opacity(0.55).lineSpacing(4).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(34)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: [team.color.opacity(0.28), theme.surface(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
            )
        }
    }
}
#endif
