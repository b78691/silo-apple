#if os(tvOS)
import SwiftUI

/// The Sports hub (LiveTV-Design/SPORTS_HUB.md): what's live now, then the
/// games by day, each with the channel to watch it on in the viewer's
/// country. Select on a game opens Where to watch; the hero's Watch plays
/// the best channel straight away.
///
/// Drawn in the Live TV theme like the guide (background, tint and
/// selection colour from Settings › Display); team colours and LIVE red
/// stay as they are.
struct SportsHubView: View {
    var onClose: () -> Void
    /// Plays `channel`; Up/Down in the player moves through `lineup`.
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    /// Opens Multiview with these channels.
    var onMultiview: ([LiveTVChannel]) -> Void

    private let center = SportsCenter.shared
    private let theme = LiveTVTheme.shared
    @State private var league: SportsLeague?
    @State private var detail: SportsFixture?
    @State private var showCountryPicker = false
    /// Played once the match page has closed (presenting the player while
    /// another cover is still going away fails).
    @State private var pendingWatch: (channel: LiveTVChannel, lineup: [LiveTVChannel])?
    @State private var pendingMultiview: [LiveTVChannel]?
    @FocusState private var focus: Focus?
    @State private var now = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Focus: Hashable {
        case heroPrimary, heroSecondary, side(String), league(String), hideScores, watchAll, card(String), country
    }

    private typealias G = LiveTVTokens.Guide

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            heroGlow
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if center.fixtures.isEmpty {
                        emptyState
                    } else {
                        if hero != nil { heroRow.padding(.top, 32) }
                        toolbar.padding(.top, 36)
                        if visible.isEmpty {
                            emptyState
                        } else {
                            ForEach(sections, id: \.id) { section in
                                shelf(section).padding(.top, 34)
                            }
                        }
                    }
                    Color.clear.frame(height: 80)
                }
            }
            .scrollClipDisabled()
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onAppear {
            center.reloadPreferences()
            center.beginLiveUpdates()
            if center.country == nil { showCountryPicker = true }
            focus = .heroPrimary
        }
        .onDisappear { center.endLiveUpdates() }
        .task { await center.load() }
        .task {
            // Kick-off times and "Later today" move on by themselves.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                now = Date()
            }
        }
        .onExitCommand { onClose() }
        .fullScreenCover(isPresented: $showCountryPicker) {
            SportsCountryPicker(initial: center.country ?? .suggested()) { picked in
                center.country = picked
                showCountryPicker = false
            }
        }
        .fullScreenCover(item: $detail, onDismiss: playPending) { fixture in
            SportsMatchView(
                fixtureID: fixture.id,
                onWatch: { channel, lineup in
                    pendingWatch = (channel, lineup)
                    detail = nil
                },
                onMultiview: { channels in
                    pendingMultiview = channels
                    detail = nil
                },
                onClose: { detail = nil }
            )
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

    // MARK: Data

    /// Games in the chosen competition (all of them with none chosen).
    private var visible: [SportsFixture] {
        center.fixtures.filter { league == nil || $0.league == league }
    }

    private func hasChannel(_ fixture: SportsFixture) -> Bool { center.bestGroup(for: fixture) != nil }

    private func inMyCountry(_ fixture: SportsFixture) -> Bool {
        guard let country = center.country else { return hasChannel(fixture) }
        return center.bestGroup(for: fixture)?.country == country
    }

    private var live: [SportsFixture] { visible.filter(\.isLive) }

    /// The big card: a live game on in the viewer's country, else any live
    /// game with a channel, else the next game with one, else the next game.
    private var hero: SportsFixture? {
        let upcoming = visible.filter { $0.state == .scheduled && $0.kickoff > now.addingTimeInterval(-15 * 60) }
        return live.first(where: inMyCountry) ?? live.first(where: hasChannel)
            ?? upcoming.first(where: inMyCountry) ?? upcoming.first(where: hasChannel)
            ?? live.first ?? upcoming.first
    }

    /// The two cards beside the hero: other live games, then what's next.
    private var side: [SportsFixture] {
        let heroID = hero?.id
        let others = live.filter { $0.id != heroID }
        let next = visible.filter { $0.state == .scheduled && $0.kickoff > now && $0.id != heroID }
        return Array((others + next).prefix(2))
    }

    private var watchAllChannels: [LiveTVChannel] {
        Array(live.compactMap { center.bestGroup(for: $0)?.primary.channel }.prefix(LiveTVMultiviewModel.capacity))
    }

    struct Section {
        var id: String
        var title: String
        var subtitle: String
        var fixtures: [SportsFixture]
    }

    /// Later today, then a row a day, then today's results.
    private var sections: [Section] {
        let calendar = Calendar.current
        var result: [Section] = []
        let shown = Set([hero?.id].compactMap { $0 } + side.map(\.id))
        let later = visible.filter {
            calendar.isDate($0.kickoff, inSameDayAs: now) && ($0.state == .scheduled || $0.isLive) && !shown.contains($0.id)
        }
        if !later.isEmpty {
            result.append(Section(id: "today", title: LiveTVText.string("livetv.sports.laterToday", "Later today"),
                                  subtitle: SportsFormat.day(now), fixtures: later))
        }
        for offset in 1...SportsCenter.futureDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { continue }
            let games = visible.filter { calendar.isDate($0.kickoff, inSameDayAs: day) }
            guard !games.isEmpty else { continue }
            let title = offset == 1 ? LiveTVText.tomorrow
                : day.formatted(.dateTime.weekday(.wide).locale(AppLanguage.formattingLocale))
            result.append(Section(id: "d\(offset)", title: title, subtitle: SportsFormat.day(day), fixtures: games))
        }
        let results = visible.filter {
            $0.state == .finished && now.timeIntervalSince($0.kickoff) < 30 * 3600
        }.reversed()
        if !results.isEmpty {
            result.append(Section(id: "results", title: LiveTVText.string("livetv.sports.results", "Results"),
                                  subtitle: center.hideScores
                                      ? LiveTVText.string("livetv.sports.scoresHidden", "Scores hidden")
                                      : LiveTVText.string("livetv.sports.lastDay", "The last day"),
                                  fixtures: Array(results)))
        }
        return result
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 22) {
            Text(LiveTVText.string("livetv.sports.title", "Sports"))
                .font(.liveTV(46, .bold)).tracking(-0.8)
            if center.isLoading {
                ProgressView().tint(.white).scaleEffect(0.8)
            }
            Spacer()
            Button { showCountryPicker = true } label: {
                LiveTVPillLabel(systemImage: "mappin.and.ellipse",
                                title: center.country.map {
                                    LiveTVText.string("livetv.sports.countryFirst", "\($0.code) channels first")
                                } ?? LiveTVText.string("livetv.sports.pickCountry", "Pick your country"),
                                height: 52, font: .liveTV(20, .medium), horizontalPadding: 22)
            }
            .buttonStyle(LiveTVFocusStyle())
            .focused($focus, equals: .country)
            LiveTVGuideClock()
        }
        .padding(.horizontal, G.pageMargin)
        .padding(.top, 58)
        .focusSection()
    }

    // MARK: Hero

    private var heroGlow: some View {
        let fixture = hero
        return ZStack {
            RadialGradient(colors: [(fixture?.home.color ?? .clear).opacity(0.22), .clear],
                           center: UnitPoint(x: 0.1, y: 0.05), startRadius: 0, endRadius: 650)
            RadialGradient(colors: [(fixture?.away.color ?? .clear).opacity(0.26), .clear],
                           center: UnitPoint(x: 0.55, y: 0.05), startRadius: 0, endRadius: 650)
        }
        .frame(width: 1920, height: 1080)
        .animation(LiveTVTokens.ease(LiveTVTokens.glowDuration), value: fixture?.id)
        .allowsHitTesting(false)
    }

    private var heroRow: some View {
        HStack(alignment: .top, spacing: 24) {
            if let hero { heroCard(hero) }
            VStack(spacing: 20) {
                ForEach(side) { fixture in
                    Button { detail = fixture } label: { sideCard(fixture) }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.07), foreground: .white, cornerRadius: 22))
                        .focused($focus, equals: .side(fixture.id))
                }
            }
            .frame(width: 560)
            .focusSection()
        }
        .padding(.horizontal, G.pageMargin)
    }

    private func heroCard(_ fixture: SportsFixture) -> some View {
        let best = center.bestGroup(for: fixture)
        let score = SportsFormat.score(fixture, hidden: center.hideScores)
        let total = center.channelGroups(for: fixture).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                if fixture.isLive {
                    LiveTVStatusPill(kind: .live)
                } else if fixture.state == .scheduled {
                    LiveTVStatusPill(kind: .upNext)
                }
                Text(verbatim: fixture.league.name.uppercased())
                    .font(.liveTV(18, .bold)).tracking(1.6).opacity(0.82)
                Spacer()
                if fixture.isLive || fixture.state == .finished {
                    Text(verbatim: fixture.statusText ?? "").font(.liveTV(30, .bold).monospacedDigit())
                } else {
                    Text(verbatim: SportsFormat.kickoff(fixture.kickoff, now: now)).font(.liveTV(28, .bold).monospacedDigit())
                }
            }
            Spacer(minLength: 0)
            if let race = fixture.race {
                heroRace(fixture, race)
            } else {
                HStack(spacing: 0) {
                    HStack(spacing: 24) {
                        SportsCrest(team: fixture.home, size: 104, ringed: true)
                        Text(fixture.home.shortName).font(.liveTV(40, .bold)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: score.map { "\($0.home) – \($0.away)" } ?? "v")
                        .font(.liveTV(score == nil ? 64 : 108, .heavy).monospacedDigit())
                        .tracking(-2)
                        .padding(.horizontal, 32)
                        .contentTransition(.numericText())
                    HStack(spacing: 24) {
                        Text(fixture.away.shortName).font(.liveTV(40, .bold)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.7)
                        SportsCrest(team: fixture.away, size: 104, ringed: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                heroPrimary(fixture, best: best)
                Button { detail = fixture } label: {
                    LiveTVPillLabel(systemImage: "tv",
                                    title: total > 0
                                        ? LiveTVText.string("livetv.sports.whereCount", "Where to watch · \(total)")
                                        : LiveTVText.string("livetv.sports.where", "Where to watch"),
                                    height: 64, font: .liveTV(24, .semibold), horizontalPadding: 28)
                }
                .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.16), foreground: .white))
                .focused($focus, equals: .heroSecondary)
            }
        }
        .padding(.horizontal, 44)
        .padding(.vertical, 36)
        .frame(width: 1160, height: 370)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(
                LinearGradient(stops: [.init(color: fixture.home.color.opacity(0.62), location: 0),
                                       .init(color: Color(red: 26 / 255, green: 20 / 255, blue: 30 / 255).opacity(0.55), location: 0.47),
                                       .init(color: fixture.away.color.opacity(0.74), location: 1)],
                               startPoint: UnitPoint(x: 0, y: 0.32), endPoint: UnitPoint(x: 1, y: 0.68))
            )
        )
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 22)
        .focusSection()
    }

    /// A Formula 1 session in the hero: the Grand Prix and session on the
    /// left, the top three on the right once it has started.
    private func heroRace(_ fixture: SportsFixture, _ race: SportsRace) -> some View {
        HStack(alignment: .center, spacing: 28) {
            SportsCrest(team: fixture.home, size: 104, ringed: true)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: fixture.home.name).font(.liveTV(44, .bold)).tracking(-0.8)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: ([race.sessionName] + [fixture.venue].compactMap { $0 }).joined(separator: " · "))
                    .font(.liveTV(24, .semibold)).opacity(0.8).lineLimit(1)
            }
            Spacer(minLength: 20)
            if fixture.hasScore, !center.hideScores, !race.leaders.isEmpty {
                SportsPodium(leaders: race.leaders, size: 24)
            }
        }
    }

    /// Watch on the best channel (live), Remind me (coming up), or nothing
    /// to press when no channel in the guide shows it.
    @ViewBuilder
    private func heroPrimary(_ fixture: SportsFixture, best: SportsChannelGroup?) -> some View {
        if let best, fixture.state != .scheduled || fixture.kickoff <= now.addingTimeInterval(15 * 60) {
            Button { onWatch(best.primary.channel, center.lineup(for: fixture)) } label: {
                HStack(spacing: 14) {
                    Image(systemName: "play.fill").font(.system(size: 22, weight: .bold))
                    Text(LiveTVText.string("livetv.sports.watchOn", "Watch on \(best.name)")).font(.liveTV(24, .semibold)).lineLimit(1)
                    SportsCountryChip(country: best.country, size: 13)
                }
                .padding(.leading, 26).padding(.trailing, 30)
                .frame(height: 64)
            }
            .buttonStyle(LiveTVPrimaryStyle())
            .focused($focus, equals: .heroPrimary)
        } else if let best {
            let reminded = LiveTVReminders.shared.isSet(accountID: best.primary.channel.accountID,
                                                        streamID: best.primary.channel.streamID,
                                                        start: best.primary.programme.start)
            Button {
                LiveTVReminders.shared.toggle(channel: best.primary.channel, programme: best.primary.programme)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: reminded ? "bell.fill" : "bell").font(.system(size: 22, weight: .bold))
                    Text(reminded ? LiveTVText.string("livetv.sports.reminderSet", "Reminder set · \(best.name)")
                         : LiveTVText.string("livetv.sports.remindOn", "Remind me · \(best.name)"))
                        .font(.liveTV(24, .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 28)
                .frame(height: 64)
            }
            .buttonStyle(LiveTVPrimaryStyle())
            .focused($focus, equals: .heroPrimary)
        } else {
            Text(LiveTVText.string("livetv.sports.notInGuideLong", "Not in your guide yet. Guides list games a few days ahead."))
                .font(.liveTV(22, .medium)).opacity(0.75)
                .frame(height: 64)
        }
    }

    private func sideCard(_ fixture: SportsFixture) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if fixture.isLive { LiveTVStatusPill(kind: .live, height: 24, fontSize: 13, dotSize: 6) }
                Text(verbatim: fixture.league.name.uppercased()).font(.liveTV(15, .bold)).tracking(1.4).opacity(0.72)
                Spacer()
                if fixture.isLive {
                    Text(verbatim: fixture.statusText ?? "").font(.liveTV(20, .bold).monospacedDigit())
                } else {
                    Text(verbatim: SportsFormat.kickoff(fixture.kickoff, now: now)).font(.liveTV(20, .bold).monospacedDigit())
                }
            }
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                ForEach(fixture.lines(hideScores: center.hideScores), id: \.self) { line in
                    SportsFixtureLineView(line: line, crest: 40, font: .liveTV(24, .semibold),
                                          trailingFont: .liveTV(line.team == nil ? 22 : 30, .bold))
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(width: 560, height: 175)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(
                LinearGradient(colors: [fixture.home.color.opacity(0.30), .clear, fixture.away.color.opacity(0.16)],
                               startPoint: UnitPoint(x: 0, y: 0.32), endPoint: UnitPoint(x: 1, y: 0.68))
            )
        )
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            // Twelve leagues don't fit beside the buttons: the row scrolls as
            // focus moves along it. The inset leaves room for the focus lift.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    leaguePill(nil)
                    ForEach(SportsLeague.allCases) { leaguePill($0) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
            .padding(.horizontal, -14)
            .padding(.vertical, -14)
            .focusSection()
            Spacer(minLength: 20)
            Button { center.hideScores.toggle() } label: {
                LiveTVPillLabel(systemImage: center.hideScores ? "eye" : "eye.slash",
                                title: center.hideScores ? LiveTVText.string("livetv.sports.showScores", "Show scores")
                                    : LiveTVText.string("livetv.sports.hideScores", "Hide scores"),
                                font: .liveTV(20, .medium), horizontalPadding: 22)
            }
            .buttonStyle(LiveTVFocusStyle())
            .focused($focus, equals: .hideScores)
            let channels = watchAllChannels
            Button { onMultiview(channels) } label: {
                LiveTVPillLabel(systemImage: "square.grid.2x2",
                                title: LiveTVText.string("livetv.sports.watchAll", "Watch all \(channels.count) live"),
                                font: .liveTV(20, .medium), horizontalPadding: 22)
            }
            .buttonStyle(LiveTVFocusStyle())
            .focused($focus, equals: .watchAll)
            .disabled(channels.count < 2)
            .opacity(channels.count < 2 ? 0.4 : 1)
        }
        .padding(.horizontal, G.pageMargin)
        .focusSection()
    }

    private func leaguePill(_ value: SportsLeague?) -> some View {
        let selected = league == value
        return Button {
            withAnimation(reduceMotion ? nil : LiveTVTokens.crossfade) { league = value }
        } label: {
            Text(value?.name ?? LiveTVText.string("livetv.filter.all", "All"))
                .font(.liveTV(22, selected ? .semibold : .medium))
                .padding(.horizontal, 24)
                .frame(height: 52)
        }
        .buttonStyle(LiveTVFocusStyle(background: theme.surface(selected ? 0.16 : 0.06), foreground: .white))
        .focused($focus, equals: .league(value?.rawValue ?? "all"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Rows

    private func shelf(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(section.title).font(.liveTV(30, .bold))
                Text(section.subtitle).font(.liveTV(20)).opacity(0.6)
            }
            .padding(.horizontal, G.pageMargin)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(section.fixtures) { fixture in
                        let best = center.bestGroup(for: fixture)
                        Button { detail = fixture } label: {
                            SportsFixtureCardLabel(fixture: fixture, best: best,
                                                   otherCount: max(center.channelGroups(for: fixture).count - 1, 0),
                                                   hideScores: center.hideScores)
                        }
                        .buttonStyle(LiveTVFocusStyle(background: theme.surface(0.06), foreground: .white, cornerRadius: 20))
                        .focused($focus, equals: .card("\(section.id)|\(fixture.id)"))
                    }
                }
                .padding(.horizontal, G.pageMargin)
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
            .padding(.vertical, -20)
        }
        .focusSection()
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            if center.isLoading {
                ProgressView().tint(.white)
                Text(LiveTVText.string("livetv.sports.loading", "Getting fixtures…")).font(.liveTV(24, .medium))
            } else if center.failed {
                Text(LiveTVText.string("livetv.sports.failed", "Fixtures couldn't be loaded. Check the Apple TV's internet connection."))
                    .font(.liveTV(24, .medium)).multilineTextAlignment(.center)
                Button { Task { await center.load(force: true) } } label: {
                    LiveTVPillLabel(systemImage: "arrow.clockwise", title: LiveTVText.string("livetv.sports.retry", "Try again"))
                }
                .buttonStyle(LiveTVFocusStyle())
            } else {
                Text(league == nil
                     ? LiveTVText.string("livetv.sports.none", "No games this week.")
                     : LiveTVText.string("livetv.sports.noneLeague", "No \(league?.name ?? "") games this week."))
                    .font(.liveTV(24, .medium))
                if league != nil {
                    Button { league = nil } label: {
                        LiveTVPillLabel(systemImage: nil, title: LiveTVText.string("livetv.sports.showAll", "Show all competitions"))
                    }
                    .buttonStyle(LiveTVFocusStyle())
                }
            }
        }
        .foregroundStyle(LiveTVTokens.Color.white(0.85))
        .frame(maxWidth: 760)
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.surface(0.06)))
        .frame(width: 1920, height: center.fixtures.isEmpty ? 700 : 400)
    }
}
#endif
