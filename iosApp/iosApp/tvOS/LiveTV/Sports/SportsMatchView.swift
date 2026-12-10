#if os(tvOS)
import SwiftUI

/// Where to watch one game: the match on the left with a muted preview of
/// the channel under focus, and on the right every channel in the guide
/// that shows it, grouped by country with the viewer's country first. A
/// provider's copies of one channel (FHD, HD, SD) are one row with a badge
/// each; Select plays the best copy.
struct SportsMatchView: View {
    let fixtureID: String
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onMultiview: ([LiveTVChannel]) -> Void
    var onClose: () -> Void

    private let center = SportsCenter.shared
    private let theme = LiveTVTheme.shared
    @State private var preview = LiveTVGuidePreview()
    @State private var focusedGroupID: String?
    @State private var expanded = false
    @FocusState private var focus: Focus?
    @Environment(\.scenePhase) private var scenePhase

    enum Focus: Hashable { case back, multiview, remind, row(String), more }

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
            center.beginLiveUpdates()
            if let fixture, let first = center.bestGroup(for: fixture) {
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
        .onExitCommand { onClose() }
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
                Text(verbatim: ([fixture.league.name] + [fixture.venue].compactMap { $0 }).joined(separator: " · ").uppercased())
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
                        .tracking(-2)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 40)
                    team(fixture.away)
                }
                .padding(.top, 34)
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
            Text(LiveTVText.string("livetv.sports.where", "Where to watch"))
                .font(.liveTV(46, .bold)).tracking(-0.8)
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
            .frame(height: 840)
            .focusSection()
        }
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
                Button { onWatch(group.primary.channel, center.lineup(for: fixture)) } label: { row(group) }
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
