#if os(tvOS)
import SwiftUI

/// Live match stats over the picture: the panel on the right (or the left,
/// when Playback stats has the right) or the strip at the bottom, or the
/// reason there are none. Not focusable: the remote keeps zapping and
/// opening the controls as usual.
struct LiveMatchStatsOverlay: View {
    var controller: LiveMatchStatsController
    var hideScores: Bool
    var onLeft = false

    var body: some View {
        let isTicker = controller.layout == .ticker
        Group {
            if let snapshot = controller.snapshot {
                if isTicker {
                    LiveMatchStatsTicker(snapshot: snapshot, hideScores: hideScores, controller: controller)
                } else {
                    LiveMatchStatsPanel(snapshot: snapshot, hideScores: hideScores, controller: controller,
                                        notice: controller.notice)
                }
            } else if let notice = controller.notice {
                LiveMatchStatsNoticeCard(notice: notice, title: controller.target?.title)
            } else if controller.isLoading, let target = controller.target {
                LiveMatchStatsNoticeCard(notice: nil, title: target.title)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: isTicker ? .bottom : (onLeft ? .topLeading : .topTrailing))
        .padding(isTicker ? EdgeInsets(top: 0, leading: 72, bottom: 64, trailing: 72)
                          : EdgeInsets(top: 56, leading: 56, bottom: 56, trailing: 56))
        .allowsHitTesting(false)
    }
}

/// Keeps the player's live match stats on the right game, and updating only
/// while they could be seen: not under the guide, not in catch-up, not with
/// the app in the background.
struct LiveMatchStatsFollower: ViewModifier {
    var model: LivePlayerModel
    /// The Sports hub's game on the channel (it can be found after the
    /// channel starts).
    var fixtureID: String?
    var guideOpen: Bool
    /// The player's own work on a channel change (the provider's connection count).
    var onChannelChange: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: model.channel.streamID) { _, _ in
                onChannelChange()
                follow(model.programme)
            }
            .onChange(of: model.programme) { _, programme in follow(programme) }
            .onChange(of: fixtureID) { _, _ in follow(model.programme) }
            .onChange(of: guideOpen) { _, _ in updateVisibility() }
            .onChange(of: scenePhase) { _, _ in updateVisibility() }
            .onChange(of: model.mode) { _, _ in updateVisibility() }
    }

    private func follow(_ programme: LiveTVProgramme?) {
        model.matchStats.contextChanged(channel: model.channel, programme: programme)
    }

    private func updateVisibility() {
        var live = false
        if case .live = model.mode { live = true }
        model.matchStats.setVisible(live && !guideOpen && scenePhase == .active)
    }
}

/// "ESPN · updated 20 s ago" and, for API-Sports, what's left today. The
/// only part that changes every second, so it keeps its own clock and
/// nothing else redraws with it.
struct LiveMatchStatsFooter: View {
    var snapshot: LiveMatchStatsSnapshot
    var controller: LiveMatchStatsController
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = Self.text(snapshot, controller: controller, now: context.date)
            if compact {
                Text(verbatim: text.leading)
            } else {
                HStack {
                    Text(verbatim: text.leading)
                    Spacer()
                    if let trailing = text.trailing { Text(verbatim: trailing) }
                }
            }
        }
    }

    static func text(_ snapshot: LiveMatchStatsSnapshot, controller: LiveMatchStatsController,
                     now: Date) -> (leading: String, trailing: String?) {
        let source = snapshot.source == .espn ? "ESPN" : "API-Sports"
        let ago = max(Int(now.timeIntervalSince(snapshot.fetchedAt)), 0)
        let agoText = ago < 60
            ? LiveTVText.string("livetv.matchStats.agoSeconds", "updated \(ago) s ago")
            : LiveTVText.string("livetv.matchStats.agoMinutes", "updated \(ago / 60) min ago")
        let leading = snapshot.isFinished
            ? "\(source) · \(LiveTVText.string("livetv.matchStats.final", "final"))"
            : "\(source) · \(agoText)"
        var trailing: String?
        if snapshot.source == .apiSports, let quota = controller.quota, quota.isCurrent(now: now), let left = quota.remaining {
            trailing = LiveTVText.string("livetv.matchStats.left", "\(left) left today")
        } else if let next = controller.nextUpdate, !snapshot.isFinished {
            let seconds = max(Int(next.timeIntervalSince(now)), 0)
            trailing = seconds < 60
                ? LiveTVText.string("livetv.matchStats.nextSeconds", "next in \(seconds) s")
                : LiveTVText.string("livetv.matchStats.nextMinutes", "next in \(Int((Double(seconds) / 60).rounded(.up))) min")
        }
        return (leading, trailing)
    }
}

/// The frosted panel (design: Panel layout).
struct LiveMatchStatsPanel: View {
    var snapshot: LiveMatchStatsSnapshot
    var hideScores: Bool
    var controller: LiveMatchStatsController
    /// A pause worth saying (the day's requests used up) over the last stats.
    var notice: LiveMatchStatsNotice?

    var body: some View {
        let colors = LiveMatchStatsColors(snapshot)
        let plays = LiveMatchStatsColors.visiblePlays(snapshot, hideScores: hideScores)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                LiveMatchStatsStatus(snapshot: snapshot)
                Spacer()
                Text(LiveTVText.string("livetv.matchStats.title", "LIVE STATS"))
                    .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.5)
            }
            HStack(alignment: .center) {
                team(snapshot.home)
                Text(verbatim: LiveMatchStatsColors.score(snapshot, hidden: hideScores))
                    .font(.liveTV(hideScores ? 44 : 70, .heavy).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 170)
                team(snapshot.away)
            }
            .padding(.top, 24)
            if !hideScores { scorers.padding(.top, 10) }
            VStack(spacing: 15) {
                ForEach(snapshot.stats.prefix(6)) { line in
                    VStack(spacing: 8) {
                        HStack {
                            Text(verbatim: line.home).font(.liveTV(22, .bold).monospacedDigit())
                                .frame(width: 90, alignment: .leading)
                            Text(verbatim: line.label).font(.liveTV(18)).opacity(0.72)
                                .frame(maxWidth: .infinity).lineLimit(1)
                            Text(verbatim: line.away).font(.liveTV(22, .bold).monospacedDigit())
                                .frame(width: 90, alignment: .trailing)
                        }
                        SportsShareBar(share: line.homeShare, home: colors.home, away: colors.away, width: 476, height: 8)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 24)
            if !plays.isEmpty {
                Text(LiveTVText.string("livetv.matchStats.latest", "LATEST"))
                    .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.5)
                    .padding(.top, 22).padding(.bottom, 4)
                ForEach(plays.prefix(3)) { play in
                    LiveMatchStatsPlayRow(play: play)
                }
            }
            Spacer(minLength: 12)
            if let notice, let line = LiveMatchStatsNoticeCard.inline(notice) {
                Text(verbatim: line).font(.liveTV(17, .semibold)).foregroundStyle(LiveTVTokens.Color.warning)
                    .padding(.bottom, 10)
            }
            Divider().overlay(LiveTVTokens.Color.white(0.1))
            LiveMatchStatsFooter(snapshot: snapshot, controller: controller)
            .font(.liveTV(17))
            .foregroundStyle(LiveTVTokens.Color.white(0.5))
            .padding(.top, 14)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 30)
        .frame(width: 540)
        .frame(maxHeight: .infinity, alignment: .top)
        .liveMatchStatsGlass(radius: 28)
        .foregroundStyle(.white)
    }

    private func team(_ team: SportsTeam) -> some View {
        VStack(spacing: 12) {
            SportsCrest(team: team, size: 76)
            Text(verbatim: team.shortName).font(.liveTV(22, .bold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    /// Who scored, under each side.
    private var scorers: some View {
        let goals = snapshot.plays.filter { $0.kind == .goal }.reversed()
        func lines(_ side: String) -> String {
            goals.filter { $0.teamID == side }.map { "\($0.title) \($0.clock)" }.joined(separator: "\n")
        }
        return HStack(alignment: .top) {
            Text(verbatim: lines("home")).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: lines("away")).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.liveTV(17))
        .foregroundStyle(LiveTVTokens.Color.white(0.6))
        .lineLimit(4)
    }
}

/// The strip along the bottom (design: Ticker layout).
struct LiveMatchStatsTicker: View {
    var snapshot: LiveMatchStatsSnapshot
    var hideScores: Bool
    var controller: LiveMatchStatsController

    var body: some View {
        let colors = LiveMatchStatsColors(snapshot)
        let latest = LiveMatchStatsColors.visiblePlays(snapshot, hideScores: hideScores).first
        HStack(spacing: 30) {
            HStack(spacing: 14) {
                SportsCrest(team: snapshot.home, size: 46)
                Text(verbatim: LiveMatchStatsColors.score(snapshot, hidden: hideScores))
                    .font(.liveTV(38, .heavy).monospacedDigit()).lineLimit(1).fixedSize()
                SportsCrest(team: snapshot.away, size: 46)
            }
            LiveMatchStatsStatus(snapshot: snapshot, showsCompetition: false)
            separator
            ForEach(snapshot.stats.prefix(4)) { line in
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Text(verbatim: line.home).font(.liveTV(20, .semibold).monospacedDigit())
                        Spacer(minLength: 4)
                        Text(verbatim: line.label.uppercased()).font(.liveTV(13, .semibold)).tracking(1)
                            .opacity(0.55).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        Text(verbatim: line.away).font(.liveTV(20, .semibold).monospacedDigit())
                    }
                    SportsShareBar(share: line.homeShare, home: colors.home, away: colors.away, width: 190, height: 6)
                }
                .frame(width: 190)
            }
            separator
            VStack(alignment: .trailing, spacing: 4) {
                if let latest {
                    Text(verbatim: "\(latest.clock) \(latest.title)").font(.liveTV(19, .medium)).lineLimit(1)
                }
                LiveMatchStatsFooter(snapshot: snapshot, controller: controller, compact: true)
                    .font(.liveTV(15)).opacity(0.5).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 28)
        .frame(height: 112)
        .frame(maxWidth: .infinity)
        .liveMatchStatsGlass(radius: 24)
        .foregroundStyle(.white)
    }

    private var separator: some View {
        Rectangle().fill(LiveTVTokens.Color.white(0.12)).frame(width: 1, height: 60)
    }
}

/// "● 67' · PREMIER LEAGUE".
struct LiveMatchStatsStatus: View {
    var snapshot: LiveMatchStatsSnapshot
    var showsCompetition = true

    var body: some View {
        HStack(spacing: 10) {
            if let status = snapshot.status {
                if !snapshot.isFinished {
                    Circle().fill(LiveTVTokens.Color.live).frame(width: 10, height: 10)
                }
                Text(verbatim: status).font(.liveTV(17, .bold).monospacedDigit())
                    .foregroundStyle(snapshot.isFinished ? .white : LiveTVTokens.Color.live)
            }
            if showsCompetition, let competition = snapshot.competition {
                Text(verbatim: competition.uppercased()).font(.liveTV(16, .bold)).tracking(1.6).opacity(0.5).lineLimit(1)
            }
        }
    }
}

struct LiveMatchStatsPlayRow: View {
    var play: SportsPlay

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: play.clock).font(.liveTV(19, .semibold).monospacedDigit()).opacity(0.55)
                .frame(width: 64, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
            icon.frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: play.title).font(.liveTV(19, .medium)).lineLimit(1)
                if let detail = play.detail {
                    Text(verbatim: detail).font(.liveTV(15)).opacity(0.55).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch play.kind {
        case .goal: Image(systemName: "soccerball").font(.system(size: 19, weight: .semibold))
        case .score: Image(systemName: "plus.circle.fill").font(.system(size: 18, weight: .semibold)).opacity(0.85)
        case .yellowCard: RoundedRectangle(cornerRadius: 2).fill(LiveTVTokens.Color.warning).frame(width: 14, height: 19)
        case .redCard: RoundedRectangle(cornerRadius: 2).fill(LiveTVTokens.Color.live).frame(width: 14, height: 19)
        case .substitution: Image(systemName: "arrow.left.arrow.right").font(.system(size: 17, weight: .bold)).opacity(0.8)
        }
    }
}

/// Shown in the stats' place: still loading, or why there are none.
struct LiveMatchStatsNoticeCard: View {
    /// nil: loading.
    var notice: LiveMatchStatsNotice?
    var title: String?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if notice == nil {
                ProgressView().tint(.white).frame(width: 36, height: 36)
            } else {
                Image(systemName: symbol).font(.system(size: 20, weight: .bold))
                    .foregroundStyle(symbolColor == LiveTVTokens.Color.warning ? .black : .white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(symbolColor))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: heading).font(.liveTV(22, .semibold))
                Text(verbatim: message).font(.liveTV(18)).foregroundStyle(LiveTVTokens.Color.white(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .frame(width: 540, alignment: .leading)
        .liveMatchStatsGlass(radius: 24)
        .foregroundStyle(.white)
    }

    private var symbol: String {
        switch notice {
        case .noKey, .notFound: return "magnifyingglass"
        case .badKey: return "key.fill"
        case .planExcludesSeason: return "exclamationmark"
        case .dailyLimit: return "hourglass"
        case .unavailable, nil: return "wifi.exclamationmark"
        }
    }

    private var symbolColor: Color {
        switch notice {
        case .planExcludesSeason: return LiveTVTokens.Color.warning
        case .dailyLimit, .badKey: return LiveTVTokens.Color.live
        default: return LiveTVTokens.Color.white(0.18)
        }
    }

    private var heading: String {
        switch notice {
        case nil: return LiveTVText.string("livetv.matchStats.loading", "Getting live stats…")
        case .noKey: return LiveTVText.string("livetv.matchStats.noKey", "ESPN doesn't have this match")
        case .badKey: return LiveTVText.string("livetv.matchStats.badKey", "API-Sports didn't accept your key")
        case .planExcludesSeason: return LiveTVText.string("livetv.matchStats.plan", "Your plan doesn't include this season")
        case .dailyLimit: return LiveTVText.string("livetv.matchStats.limit", "No requests left today")
        case .notFound: return LiveTVText.string("livetv.matchStats.notFound", "Couldn't find this match on API-Sports")
        case .unavailable: return LiveTVText.string("livetv.matchStats.unavailable", "Live stats aren't available right now")
        }
    }

    private var message: String {
        switch notice {
        case nil: return title ?? ""
        case .noKey:
            return LiveTVText.string("livetv.matchStats.noKeyBody",
                                     "Add your own API-Sports key in Settings › Sports to cover more matches.")
        case .badKey:
            return LiveTVText.string("livetv.matchStats.badKeyBody", "Check the key in Settings › Sports.")
        case .planExcludesSeason:
            return LiveTVText.string("livetv.matchStats.planBody",
                                     "API-Sports' free plan only covers past seasons. Live matches need a paid plan.")
        case .dailyLimit(let resets):
            return LiveTVText.string("livetv.matchStats.limitBody",
                                     "Stats come back after \(LiveTVGuideFormat.clock(resets)).")
        case .notFound:
            return LiveTVText.string("livetv.matchStats.notFoundBody",
                                     "It isn't among API-Sports' live games. It won't be looked up again.")
        case .unavailable:
            return LiveTVText.string("livetv.matchStats.unavailableBody", "Trying again in a few minutes.")
        }
    }

    /// One line for a pause shown under stats that are still on screen.
    static func inline(_ notice: LiveMatchStatsNotice) -> String? {
        switch notice {
        case .dailyLimit(let resets):
            return LiveTVText.string("livetv.matchStats.limitInline",
                                     "No requests left today: stats stop here until \(LiveTVGuideFormat.clock(resets)).")
        case .unavailable:
            return LiveTVText.string("livetv.matchStats.unavailableInline", "Can't update right now: trying again soon.")
        default:
            return nil
        }
    }
}

/// Bar colours, the score and which events show.
struct LiveMatchStatsColors {
    var home: Color
    var away: Color

    /// The clubs' colours, or red and blue when they're missing or alike.
    init(_ snapshot: LiveMatchStatsSnapshot) {
        let h = snapshot.home.colorHex?.lowercased(), a = snapshot.away.colorHex?.lowercased()
        if let h, let a, h != a {
            home = Color(liveTVHex: h)
            away = Color(liveTVHex: a)
        } else {
            home = Color(liveTVHex: "e0222d")
            away = Color(liveTVHex: "2b63c6")
        }
    }

    static func score(_ snapshot: LiveMatchStatsSnapshot, hidden: Bool) -> String {
        guard !hidden else { return "v" }
        return "\(snapshot.homeScore ?? "0") – \(snapshot.awayScore ?? "0")"
    }

    /// With scores hidden, goals aren't listed either.
    static func visiblePlays(_ snapshot: LiveMatchStatsSnapshot, hideScores: Bool) -> [SportsPlay] {
        hideScores ? snapshot.plays.filter { $0.kind != .goal && $0.kind != .score } : snapshot.plays
    }
}

private extension View {
    /// The player's frosted panels (Playback Menu, stats).
    func liveMatchStatsGlass(radius: CGFloat) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.74))
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.45), radius: 30, y: 24)
    }
}
#endif
