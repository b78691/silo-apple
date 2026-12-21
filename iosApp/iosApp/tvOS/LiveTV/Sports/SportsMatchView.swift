#if os(tvOS)
import SwiftUI

/// One game: the match on the left with a muted preview of the channel
/// under focus, and on the right four tabs. Where to watch (first, and
/// where the page opens) lists every channel in the guide that shows it,
/// grouped by country with the viewer's country first; a provider's copies
/// of one channel (FHD, HD, SD) are one row with a badge each, and Select
/// plays the best copy. Match Centre, Form & H2H and Table come from ESPN
/// (`SportsInsights`), asked for only when their tab is opened.
struct SportsMatchView: View {
    let fixtureID: String
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onMultiview: ([LiveTVChannel]) -> Void
    var onClose: () -> Void
    /// The tab it opens on (Where to watch; demo mode picks another).
    var initialTab: SportsMatchTab = .watch

    private let center = SportsCenter.shared
    private let theme = LiveTVTheme.shared
    @State private var preview = LiveTVGuidePreview()
    @State private var focusedGroupID: String?
    @State private var expanded = false
    @State private var tab: SportsMatchTab = .watch
    /// Hide scores is on and the viewer asked to see this game's tabs.
    @State private var revealed = false
    @State private var showFollow = false
    @State private var teamPage: SportsFavourite?
    @State private var pendingWatch: (channel: LiveTVChannel, lineup: [LiveTVChannel])?
    @State private var pendingMultiview: [LiveTVChannel]?
    @FocusState private var focus: Focus?
    @Environment(\.scenePhase) private var scenePhase

    enum Focus: Hashable { case back, multiview, remind, follow, tab(SportsMatchTab), row(String), more }

    private let insights = SportsInsights.shared

    /// Countries shown before "More countries".
    static let collapsedCountries = 3

    private var fixture: SportsFixture? { center.fixture(id: fixtureID) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            if let fixture {
                glow(fixture)
                HStack(alignment: .top, spacing: 72) {
                    left(fixture).frame(width: 720, alignment: .leading)
                    right(fixture).frame(width: 952, alignment: .leading)
                }
                .padding(.leading, LiveTVTokens.Guide.pageMargin)
                .padding(.top, 110)
            }
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onAppear {
            tab = initialTab
            center.beginLiveUpdates()
            if initialTab != .watch {
                focus = .tab(initialTab)
            } else if let fixture, let first = center.bestGroup(for: fixture) {
                focus = .row(first.id)
            }
            preview.show(previewChannel)
        }
        .onDisappear {
            center.endLiveUpdates()
            preview.stop(releasingEngine: true)
        }
        .onChange(of: focus) { _, new in
            if case .row(let id) = new { focusedGroupID = id }
        }
        .onChange(of: previewKey) { _, _ in preview.show(previewChannel) }
        .task(id: tab) { await loadTab() }
        .task(id: pollKey) {
            // The Match Centre of a live game: once a minute while it's on
            // screen (the details' own freshness check keeps it to that).
            guard tab == .centre, fixture?.isLive == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled, let fixture else { return }
                await insights.loadDetails(for: fixture)
            }
        }
        .onExitCommand { onClose() }
        .confirmationDialog(LiveTVText.string("livetv.sports.followTitle", "Follow a team"), isPresented: $showFollow) {
            if let fixture {
                ForEach([fixture.home, fixture.away], id: \.id) { team in
                    let following = center.isFollowing(team, in: fixture.league)
                    Button(following ? LiveTVText.string("livetv.sports.unfollowTeam", "Stop following \(team.shortName)")
                           : LiveTVText.string("livetv.sports.followTeam", "Follow \(team.shortName)")) {
                        center.toggleFollow(team, in: fixture.league)
                    }
                }
            }
            Button(LiveTVText.string("livetv.entry.cancel", "Cancel"), role: .cancel) {}
        } message: {
            Text(LiveTVText.string("livetv.sports.followMessage", "Followed teams are in My Teams, and their games are starred."))
        }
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

    private var pollKey: String { "\(tab)-\(fixture?.isLive == true)" }

    private func loadTab() async {
        guard let fixture else { return }
        switch tab {
        case .watch: break
        case .centre: await insights.loadDetails(for: fixture)
        case .form:
            await insights.loadDetails(for: fixture)
            await insights.loadTable(fixture.league)
        case .table: await insights.loadTable(fixture.league)
        }
    }

    // MARK: Left

    private func glow(_ fixture: SportsFixture) -> some View {
        ZStack {
            RadialGradient(colors: [fixture.home.color.opacity(0.2), .clear], center: UnitPoint(x: 0.05, y: 0.05),
                           startRadius: 0, endRadius: 560)
            RadialGradient(colors: [fixture.away.color.opacity(0.24), .clear], center: UnitPoint(x: 0.4, y: 0.05),
                           startRadius: 0, endRadius: 560)
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
    }

    private func left(_ fixture: SportsFixture) -> some View {
        let score = SportsFormat.score(fixture, hidden: center.hideScores)
        let best = center.bestGroup(for: fixture)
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

            HStack(spacing: 14) {
                SportsStatusLabel(fixture: fixture, size: 22)
                if fixture.state == .scheduled {
                    Text(verbatim: "· \(SportsFormat.kickoff(fixture.kickoff))").font(.liveTV(20, .semibold)).opacity(0.8)
                }
                Text(verbatim: SportsFormat.competitionLine(fixture).uppercased())
                    .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72).lineLimit(1)
            }
            .padding(.top, 26)

            if let race = fixture.race {
                HStack(alignment: .top, spacing: 28) {
                    SportsCrest(team: fixture.home, size: 104, ringed: true)
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: fixture.home.name).font(.liveTV(40, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                            Text(verbatim: race.sessionName).font(.liveTV(26, .semibold)).opacity(0.8)
                        }
                        if fixture.hasScore, !center.hideScores, !race.leaders.isEmpty {
                            SportsPodium(leaders: race.leaders, size: 24)
                        }
                    }
                }
                .padding(.top, 34)
            } else {
                HStack(spacing: 0) {
                    team(fixture.home)
                    Text(verbatim: score.map { "\($0.home) – \($0.away)" } ?? "v")
                        .font(.liveTV(score == nil ? 56 : 92, .heavy).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(1)
                        .tracking(-2)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 40)
                    team(fixture.away)
                }
                .padding(.top, 34)
                if score != nil, let method = fixture.fight?.method {
                    Text(verbatim: method).font(.liveTV(24, .semibold)).opacity(0.8)
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 14) {
                if fixture.isLive, let best {
                    Button { onMultiview([best.primary.channel]) } label: {
                        LiveTVPillLabel(systemImage: "square.grid.2x2",
                                        title: LiveTVText.string("livetv.more.multiview", "Add to Multiview"),
                                        height: 60, font: .liveTV(22, .semibold))
                    }
                    .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                    .focused($focus, equals: .multiview)
                }
                if fixture.state == .scheduled, let best {
                    let reminded = LiveTVReminders.shared.isSet(accountID: best.primary.channel.accountID,
                                                                streamID: best.primary.channel.streamID,
                                                                start: best.primary.programme.start)
                    Button {
                        LiveTVReminders.shared.toggle(channel: best.primary.channel, programme: best.primary.programme)
                    } label: {
                        LiveTVPillLabel(systemImage: reminded ? "bell.fill" : "bell",
                                        title: reminded ? LiveTVText.string("livetv.more.cancelReminder", "Cancel reminder")
                                            : LiveTVText.string("livetv.more.remind", "Remind me"),
                                        height: 60, font: .liveTV(22, .semibold))
                    }
                    .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                    .focused($focus, equals: .remind)
                }
                if fixture.hasTeams {
                    let followed = [fixture.home, fixture.away].filter { center.isFollowing($0, in: fixture.league) }
                    Button { showFollow = true } label: {
                        LiveTVPillLabel(systemImage: followed.isEmpty ? "star" : "star.fill",
                                        title: followed.count == 1
                                            ? LiveTVText.string("livetv.sports.followingTeam", "Following \(followed[0].shortName)")
                                            : (followed.count == 2 ? LiveTVText.string("livetv.sports.followingBoth", "Following both")
                                               : LiveTVText.string("livetv.sports.followATeam", "Follow a team")),
                                        height: 60, font: .liveTV(22, .semibold))
                    }
                    .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.14), foreground: .white))
                    .focused($focus, equals: .follow)
                }
            }
            .padding(.top, 34)
            .focusSection()

            previewTile.padding(.top, 36)
        }
    }

    private func team(_ team: SportsTeam) -> some View {
        VStack(spacing: 12) {
            SportsCrest(team: team, size: 104, ringed: true)
            Text(team.shortName).font(.liveTV(30, .bold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Preview

    private var focusedGroup: SportsChannelGroup? {
        guard let fixture else { return nil }
        let groups = center.channelGroups(for: fixture)
        return groups.first { $0.id == focusedGroupID } ?? center.bestGroup(for: fixture)
    }

    private var previewChannel: LiveTVChannel? {
        guard scenePhase == .active else { return nil }
        return focusedGroup?.primary.channel
    }

    private var previewKey: String {
        previewChannel.map { "\($0.accountID)#\($0.streamID)" } ?? ""
    }

    private var previewTile: some View {
        let size = LiveTVTokens.Guide.previewSize
        let group = focusedGroup
        return ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(theme.surface(0.07))
            if let channel = group?.primary.channel {
                LiveTVChannelLogo(channel: channel, side: 96, cornerRadius: 20, monoSize: 24)
                    .frame(width: size.width, height: size.height)
                LiveTVGuidePreviewPicture(preview: preview, streamID: channel.streamID)
            }
            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if let group {
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name).font(.liveTV(24, .bold)).lineLimit(1)
                    Text(group.primary.programme.title).font(.liveTV(17)).opacity(0.78).lineLimit(1)
                }
                .padding(20)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 22)
        .accessibilityHidden(true)
    }

    // MARK: Right

    private func right(_ fixture: SportsFixture) -> some View {
        let countries = center.countries(for: fixture)
        let channelCount = countries.reduce(0) { $0 + $1.1.count }
        let shown = expanded ? countries : Array(countries.prefix(Self.collapsedCountries))
        let hidden = countries.dropFirst(Self.collapsedCountries)
        let other = LiveTVText.string("livetv.sports.otherCountry", "Other")
        let hiddenNames = hidden.map { $0.0?.name ?? other }.joined(separator: ", ")
        let hiddenCount = hidden.count
        return VStack(alignment: .leading, spacing: 0) {
            tabBar(fixture, channelCount: channelCount)
            if tab == .watch {
                watchList(fixture, countries: countries, channelCount: channelCount, shown: shown, hidden: Array(hidden),
                          hiddenNames: hiddenNames, hiddenCount: hiddenCount)
            } else if center.hideScores && !revealed && tab != .table {
                SportsSpoilerCover { revealed = true }
            } else {
                tabContent(fixture)
            }
        }
    }

    // MARK: Tabs

    private func tabBar(_ fixture: SportsFixture, channelCount: Int) -> some View {
        let tabs: [SportsMatchTab] = fixture.hasTeams ? SportsMatchTab.allCases : (fixture.league.hasTable ? [.watch, .table] : [.watch])
        return HStack(spacing: 8) {
            ForEach(tabs, id: \.self) { value in
                let selected = tab == value
                Button { tab = value } label: {
                    Text(tabTitle(value, channelCount: channelCount))
                        .font(.liveTV(21, .semibold))
                        .padding(.horizontal, 24)
                        .frame(height: 54)
                }
                .buttonStyle(LiveTVFocusStyle(background: theme.surface(selected ? 0.16 : 0.0), foreground: .white))
                .focused($focus, equals: .tab(value))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Capsule().fill(theme.surface(0.06)))
        .focusSection()
    }

    private func tabTitle(_ tab: SportsMatchTab, channelCount: Int) -> String {
        switch tab {
        case .watch:
            return channelCount > 0 ? LiveTVText.string("livetv.sports.whereCount", "Where to watch · \(channelCount)")
                : LiveTVText.string("livetv.sports.where", "Where to watch")
        case .centre: return LiveTVText.string("livetv.sports.matchCentre", "Match Centre")
        case .form: return LiveTVText.string("livetv.sports.formTab", "Form & H2H")
        case .table:
            return fixture?.league.isCollege == true ? LiveTVText.string("livetv.sports.apTop25", "AP Top 25")
                : LiveTVText.string("livetv.sports.table", "Table")
        }
    }

    @ViewBuilder
    private func tabContent(_ fixture: SportsFixture) -> some View {
        let detailsKey = SportsInsights.detailsKey(fixture.id)
        let tableKey = SportsInsights.tableKey(fixture.league)
        Group {
            switch tab {
            case .watch:
                EmptyView()
            case .centre:
                SportsMatchCentrePane(fixture: fixture, details: insights.matchDetails(fixture.id),
                                      loading: insights.isLoading(detailsKey) || !insights.hasFailed(detailsKey),
                                      failed: insights.hasFailed(detailsKey))
            case .form:
                SportsFormPane(fixture: fixture, details: insights.matchDetails(fixture.id), table: insights.table(fixture.league),
                               loading: insights.isLoading(detailsKey) || !insights.hasFailed(detailsKey),
                               failed: insights.hasFailed(detailsKey))
            case .table:
                if let table = insights.table(fixture.league), !table.groups.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        SportsTableList(table: table, highlighted: [fixture.home.id, fixture.away.id], width: 920,
                                        columnWidth: table.columns.count > 5 ? 56 : 66) { row in
                            guard SportsTeamView.canOpen(row.team, league: fixture.league) else { return }
                            teamPage = SportsFavourite(league: fixture.league, team: center.enriched(row.team))
                        }
                        .padding(.vertical, 20)
                        .padding(.horizontal, 16)
                    }
                    .scrollClipDisabled()
                    .padding(.horizontal, -16)
                    .frame(height: 760)
                    .focusSection()
                } else {
                    SportsInsightPlaceholder(loading: insights.isLoading(tableKey) || !insights.hasFailed(tableKey),
                                             failed: insights.hasFailed(tableKey),
                                             empty: LiveTVText.string("livetv.sports.tableNone", "No table for this competition."))
                }
            }
        }
        .padding(.top, 28)
    }

    private func watchList(_ fixture: SportsFixture, countries: [(SportsCountry?, [SportsChannelGroup])], channelCount: Int,
                           shown: [(SportsCountry?, [SportsChannelGroup])], hidden: [(SportsCountry?, [SportsChannelGroup])],
                           hiddenNames: String, hiddenCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: 18, weight: .semibold))
                Text(channelCount == 0
                     ? LiveTVText.string("livetv.sports.noneFound", "No channel in your guide shows this game yet")
                     : LiveTVText.string("livetv.sports.foundIn", "Found in your provider's guide · \(channelCount) channels in \(countries.count) countries"))
                    .font(.liveTV(20))
            }
            .opacity(0.62)
            .padding(.top, 10)

            if channelCount == 0 {
                Text(LiveTVText.string("livetv.sports.noneFoundSub",
                                       "Guides usually list games a few days ahead, and the channel appears here once yours does."))
                    .font(.liveTV(22)).opacity(0.7).lineSpacing(6)
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.top, 40)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 34) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, entry in
                        countrySection(entry.0, entry.1, fixture: fixture)
                    }
                    if !expanded, !hidden.isEmpty {
                        Button { expanded = true } label: {
                            HStack {
                                Text(LiveTVText.string("livetv.sports.moreCountries", "\(hiddenCount) more countries · \(hiddenNames)"))
                                    .font(.liveTV(21, .medium)).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.down").font(.system(size: 18, weight: .bold))
                            }
                            .padding(.horizontal, 22)
                            .frame(height: 72)
                        }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.05), foreground: LiveTVTokens.Color.white(0.85),
                                                      cornerRadius: 14))
                        .focused($focus, equals: .more)
                    }
                }
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -16)
            .padding(.top, 10)
            .frame(height: 780)
            .focusSection()
        }
        .padding(.top, 18)
    }

    private func countrySection(_ country: SportsCountry?, _ groups: [SportsChannelGroup], fixture: SportsFixture) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SportsCountryChip(country: country)
                Text(verbatim: (country?.name ?? LiveTVText.string("livetv.sports.otherCountry", "Other")).uppercased())
                    .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.72)
                if country != nil, country == center.country {
                    Text(LiveTVText.string("livetv.sports.yourCountry", "· YOUR COUNTRY"))
                        .font(.liveTV(16, .bold)).tracking(1.6)
                        .foregroundStyle(LiveTVTokens.Color.activeText)
                }
            }
            ForEach(groups) { group in
                Button {
                    // Before this page goes, which stops the preview.
                    LiveTVGuidePreview.handOver(group.primary.channel)
                    onWatch(group.primary.channel, center.lineup(for: fixture))
                } label: { row(group) }
                    .buttonStyle(LiveTVFocusStyle(foreground: .white, cornerRadius: LiveTVTokens.Guide.cellRadius))
                    .focused($focus, equals: .row(group.id))
            }
        }
    }

    private func row(_ group: SportsChannelGroup) -> some View {
        let channel = group.primary.channel
        return HStack(spacing: 18) {
            LiveTVChannelLogo(channel: channel, side: 60, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    LiveTVScrollingText(text: group.name, font: .liveTV(22, .semibold))
                    Text(verbatim: "\(channel.number)").font(.liveTV(18, .semibold).monospacedDigit()).opacity(0.55)
                }
                Text(group.primary.programme.title).font(.liveTV(18)).opacity(0.66).lineLimit(1)
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                ForEach(group.badges, id: \.self) { badge in
                    Text(verbatim: badge).font(.liveTV(12, .bold)).tracking(1)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary))
                }
            }
            Image(systemName: "play.fill").font(.system(size: 20, weight: .bold))
        }
        .padding(.leading, 14)
        .padding(.trailing, 22)
        .frame(height: LiveTVTokens.Guide.rowHeight)
        .frame(maxWidth: .infinity)
    }
}
#endif
