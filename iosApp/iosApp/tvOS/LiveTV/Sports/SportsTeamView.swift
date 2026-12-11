#if os(tvOS)
import SwiftUI

/// One team: its crest, place and form on the left; its next game (Watch
/// or Remind on the channel in the viewer's guide), the fixtures after it
/// and the latest results on the right. Follow adds it to My Teams.
///
/// The schedule is asked for once a day (or when one of its games
/// finishes); the next game this week comes from the hub's own fixtures.
struct SportsTeamView: View {
    var team: SportsFavourite
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onMultiview: ([LiveTVChannel]) -> Void
    var onClose: () -> Void

    private let center = SportsCenter.shared
    private let insights = SportsInsights.shared
    private let theme = LiveTVTheme.shared
    @State private var detail: SportsFixture?
    @State private var showTable = false
    @State private var pendingWatch: (channel: LiveTVChannel, lineup: [LiveTVChannel])?
    @State private var pendingMultiview: [LiveTVChannel]?
    @FocusState private var focus: Focus?

    enum Focus: Hashable { case back, follow, table, next, row(String) }

    /// A team ESPN has a page for (not a driver, not a TheSportsDB stand-in).
    static func canOpen(_ team: SportsTeam, league: SportsLeague) -> Bool {
        !league.isMotorsport && !team.id.hasPrefix("sdb:") && !team.id.hasPrefix("driver:")
    }

    private var club: SportsTeam { center.enriched(team.team) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            RadialGradient(colors: [club.color.opacity(0.30), .clear], center: UnitPoint(x: 0.08, y: 0.08),
                           startRadius: 0, endRadius: 800)
            HStack(alignment: .top, spacing: 72) {
                left.frame(width: 560, alignment: .leading)
                right.frame(width: 1112, alignment: .leading)
            }
            .padding(.leading, LiveTVTokens.Guide.pageMargin)
            .padding(.top, 58)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onAppear { focus = .follow }
        .task {
            await insights.loadSchedule(team)
            await insights.loadTable(team.league)
        }
        .onExitCommand { onClose() }
        .fullScreenCover(item: $detail, onDismiss: playPending) { fixture in
            SportsMatchView(fixtureID: fixture.id,
                            onWatch: { channel, lineup in pendingWatch = (channel, lineup); detail = nil },
                            onMultiview: { channels in pendingMultiview = channels; detail = nil },
                            onClose: { detail = nil })
        }
        .fullScreenCover(isPresented: $showTable, onDismiss: playPending) {
            SportsTableScreen(initialLeague: team.league,
                              onWatch: { channel, lineup in pendingWatch = (channel, lineup); showTable = false },
                              onMultiview: { channels in pendingMultiview = channels; showTable = false },
                              onClose: { showTable = false })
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

    private var schedule: SportsTeamSchedule? { insights.schedule(team) }

    /// The game now or next: the hub's copy when it has one (it has the
    /// channels), else the schedule's.
    private var nextGame: SportsFixture? {
        if let game = center.nextGame(for: team) { return game }
        guard let upcoming = schedule?.upcoming.first else { return nil }
        return center.fixture(eventID: SportsLeague.eventID(of: upcoming.id)) ?? upcoming
    }

    /// The hub's copy of a schedule game (it has the channels and live score).
    private func hubCopy(_ fixture: SportsFixture) -> SportsFixture? {
        center.fixture(id: fixture.id) ?? center.fixture(eventID: SportsLeague.eventID(of: fixture.id))
    }

    // MARK: Left

    private var left: some View {
        let following = center.isFollowing(team.team, in: team.league)
        let table = insights.table(team.league)
        let form = (schedule?.results.prefix(5) ?? []).reversed().compactMap { $0.result(for: club.id) }
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: onClose) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .bold))
                    Text(LiveTVText.string("livetv.sports.title", "Sports")).font(.liveTV(20, .medium))
                }
                .padding(.horizontal, 18)
                .frame(height: 44)
            }
            .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: LiveTVTokens.Color.white(0.72)))
            .focused($focus, equals: .back)

            SportsCrest(team: club, size: 180, ringed: true).padding(.top, 44)
            Text(verbatim: club.name).font(.liveTV(58, .heavy)).tracking(-1).lineLimit(2).minimumScaleFactor(0.6)
                .padding(.top, 30)
            Text(verbatim: [table?.standingLine(teamID: club.id), team.league.name].compactMap { $0 }.joined(separator: " · "))
                .font(.liveTV(24)).opacity(0.75).padding(.top, 6)
            if !form.isEmpty && !center.hideScores {
                SportsFormDots(results: form).padding(.top, 26)
            }
            HStack(spacing: 14) {
                Button { center.toggleFollow(team.team, in: team.league) } label: {
                    LiveTVPillLabel(systemImage: following ? "star.fill" : "star",
                                    title: following ? LiveTVText.string("livetv.sports.followingShort", "Following")
                                        : LiveTVText.string("livetv.sports.follow", "Follow"),
                                    height: 60, font: .liveTV(22, .semibold))
                }
                .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                .focused($focus, equals: .follow)
                Button { showTable = true } label: {
                    LiveTVPillLabel(systemImage: "list.number",
                                    title: team.league == .collegeBasketball ? LiveTVText.string("livetv.sports.apTop25", "AP Top 25")
                                        : LiveTVText.string("livetv.sports.table", "Table"),
                                    height: 60, font: .liveTV(22, .semibold))
                }
                .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                .focused($focus, equals: .table)
            }
            .padding(.top, 40)
            .focusSection()
        }
    }

    // MARK: Right

    private var right: some View {
        let next = nextGame
        let nextEventID = next.map { SportsLeague.eventID(of: $0.id) }
        let upcoming = (schedule?.upcoming ?? []).filter { SportsLeague.eventID(of: $0.id) != nextEventID }
        let results = Array((schedule?.results ?? []).prefix(5))
        let key = SportsInsights.scheduleKey(team)
        return VStack(alignment: .leading, spacing: 0) {
            Text(LiveTVText.string("livetv.sports.nextGame", "NEXT GAME")).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                .padding(.top, 72)
            if let next {
                nextCard(next).padding(.top, 14)
            } else {
                Text(insights.isLoading(key) ? LiveTVText.string("livetv.sports.loadingShort", "Loading…")
                     : (insights.hasFailed(key) ? LiveTVText.string("livetv.sports.unavailableShort", "Not available right now")
                        : LiveTVText.string("livetv.sports.noFixtures", "No games scheduled")))
                    .font(.liveTV(24)).opacity(0.6).padding(.top, 14)
            }
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(LiveTVText.string("livetv.sports.fixtures", "FIXTURES")).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                        .padding(.bottom, 8)
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(upcoming.prefix(12)) { fixture in fixtureRow(fixture) }
                        }
                        .padding(10)
                    }
                    .scrollClipDisabled()
                    .padding(-10)
                    .frame(height: 520)
                }
                .frame(width: 620, alignment: .leading)
                .focusSection()
                VStack(alignment: .leading, spacing: 6) {
                    Text(LiveTVText.string("livetv.sports.results", "Results")).textCase(.uppercase)
                        .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                        .padding(.bottom, 8)
                    ForEach(results) { fixture in resultRow(fixture) }
                }
                .frame(width: 452, alignment: .leading)
                .focusSection()
            }
            .padding(.top, 40)
        }
    }

    private func nextCard(_ fixture: SportsFixture) -> some View {
        let opponent = center.enriched(fixture.opponent(of: club.id))
        let atHome = fixture.home.id == club.id
        let best = hubCopy(fixture).flatMap { center.bestGroup(for: $0) }
        let score = SportsFormat.score(fixture, hidden: center.hideScores)
        return HStack(spacing: 28) {
            SportsCrest(team: club, size: 84, ringed: true)
            Text(verbatim: score.map { atHome ? "\($0.home)–\($0.away)" : "\($0.away)–\($0.home)" } ?? (atHome ? "v" : "@"))
                .font(.liveTV(score == nil ? 38 : 44, .heavy).monospacedDigit())
            SportsCrest(team: opponent, size: 84, ringed: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(opponent.shortName) · \(fixture.isLive ? (fixture.statusText ?? LiveTVText.live) : SportsFormat.kickoff(fixture.kickoff, now: center.now))")
                    .font(.liveTV(30, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: ([fixture.competition ?? fixture.league.name] + [fixture.venue].compactMap { $0 }).joined(separator: " · "))
                    .font(.liveTV(19)).opacity(0.8).lineLimit(1)
            }
            Spacer(minLength: 12)
            nextAction(fixture, best: best)
        }
        .padding(.horizontal, 34)
        .frame(height: 172)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(
                LinearGradient(stops: [.init(color: club.color.opacity(0.55), location: 0),
                                       .init(color: Color(red: 26 / 255, green: 20 / 255, blue: 30 / 255).opacity(0.55), location: 0.55),
                                       .init(color: opponent.color.opacity(0.7), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            )
        )
        .focusSection()
    }

    @ViewBuilder
    private func nextAction(_ fixture: SportsFixture, best: SportsChannelGroup?) -> some View {
        if let best, let copy = hubCopy(fixture), copy.state != .scheduled || copy.kickoff <= center.now.addingTimeInterval(15 * 60) {
            Button { onWatch(best.primary.channel, center.lineup(for: copy)) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill").font(.system(size: 20, weight: .bold))
                    Text(LiveTVText.string("livetv.sports.watchOn", "Watch on \(best.name)")).font(.liveTV(22, .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 26).frame(height: 62)
                .frame(maxWidth: 400)
            }
            .buttonStyle(LiveTVPrimaryStyle())
            .focused($focus, equals: .next)
        } else if let best {
            let reminded = LiveTVReminders.shared.isSet(accountID: best.primary.channel.accountID,
                                                        streamID: best.primary.channel.streamID,
                                                        start: best.primary.programme.start)
            Button { LiveTVReminders.shared.toggle(channel: best.primary.channel, programme: best.primary.programme) } label: {
                HStack(spacing: 12) {
                    Image(systemName: reminded ? "bell.fill" : "bell").font(.system(size: 20, weight: .bold))
                    Text(reminded ? LiveTVText.string("livetv.sports.reminderSet", "Reminder set · \(best.name)")
                         : LiveTVText.string("livetv.sports.remindOn", "Remind me · \(best.name)"))
                        .font(.liveTV(22, .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 26).frame(height: 62)
                .frame(maxWidth: 400)
            }
            .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.18), foreground: .white))
            .focused($focus, equals: .next)
        } else {
            Text(LiveTVText.string("livetv.sports.notInGuide", "Not in your guide yet"))
                .font(.liveTV(19)).opacity(0.65).frame(maxWidth: 220)
        }
    }

    private func fixtureRow(_ fixture: SportsFixture) -> some View {
        let copy = hubCopy(fixture)
        let opponent = center.enriched(fixture.opponent(of: club.id))
        let best = copy.flatMap { center.bestGroup(for: $0) }
        return Button { if let copy { detail = copy } } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: fixture.kickoff.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
                        .locale(AppLanguage.formattingLocale)))
                        .font(.liveTV(19, .semibold))
                    Text(verbatim: LiveTVGuideFormat.clock(fixture.kickoff)).font(.liveTV(16).monospacedDigit()).opacity(0.65)
                }
                .frame(width: 118, alignment: .leading)
                Text(verbatim: fixture.home.id == club.id ? "v" : "@").font(.liveTV(18)).opacity(0.6).frame(width: 22)
                SportsCrest(team: opponent, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: opponent.shortName).font(.liveTV(21, .semibold)).lineLimit(1)
                    Text(verbatim: (fixture.competition ?? fixture.league.name).uppercased())
                        .font(.liveTV(13, .bold)).tracking(1).opacity(0.55).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let best {
                    HStack(spacing: 8) {
                        SportsCountryChip(country: best.country)
                        Text(verbatim: best.name).font(.liveTV(16)).lineLimit(1)
                    }
                    .frame(maxWidth: 170, alignment: .trailing)
                    .opacity(0.85)
                } else {
                    Text(LiveTVText.string("livetv.sports.notInGuide", "Not in your guide yet"))
                        .font(.liveTV(15)).opacity(0.45).lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 76)
        }
        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.04), foreground: .white, focusedScale: 1.02, cornerRadius: 14))
        .focused($focus, equals: .row(fixture.id))
    }

    private func resultRow(_ fixture: SportsFixture) -> some View {
        let opponent = center.enriched(fixture.opponent(of: club.id))
        let atHome = fixture.home.id == club.id
        let hidden = center.hideScores
        let result = hidden ? nil : fixture.result(for: club.id)
        let score = hidden ? "–" : "\((atHome ? fixture.homeScore : fixture.awayScore) ?? "–")–\((atHome ? fixture.awayScore : fixture.homeScore) ?? "–")"
        return HStack(spacing: 14) {
            if let result {
                SportsFormDots(results: [result], size: 30)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surface(0.12)).frame(width: 30, height: 30)
            }
            Text(verbatim: score).font(.liveTV(21, .bold).monospacedDigit()).frame(width: 64, alignment: .leading)
            Text(verbatim: atHome ? "v" : "@").font(.liveTV(17)).opacity(0.6).frame(width: 20)
            SportsCrest(team: opponent, size: 34)
            Text(verbatim: opponent.shortName).font(.liveTV(19, .semibold)).lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: fixture.competition ?? "").font(.liveTV(14)).opacity(0.55).lineLimit(1)
        }
        .padding(.horizontal, 18)
        .frame(height: 62)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface(0.04)))
        .accessibilityElement(children: .combine)
    }
}
#endif
