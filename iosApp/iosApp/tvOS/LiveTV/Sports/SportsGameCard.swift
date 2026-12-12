#if os(tvOS)
import SwiftUI

/// Holding Select on a game in the Sports hub: Watch, follow either team,
/// or choose the channel this league always plays on ("Always Watch
/// Premier League On…"; Ask Each Time turns it off).
struct SportsGameCard: View {
    let fixture: SportsFixture
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onClose: () -> Void

    private enum Stage { case menu, pick }
    private enum Field: Hashable { case watch, followHome, followAway, league, ask, choice(String) }

    @State private var stage: Stage = .menu
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let center = SportsCenter.shared

    var body: some View {
        ZStack {
            LiveTVEditScrim()
            Group {
                switch stage {
                case .menu: menu
                case .pick: picker
                }
            }
            .liveTVEditCard()
        }
        .frame(width: 1920, height: 1080)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand { stage == .pick ? show(.menu) : onClose() }
        .onAppear { show(.menu) }
    }

    /// Watch is offered once the game is on or about to start, on a channel.
    private var isWatchable: Bool {
        center.bestGroup(for: fixture) != nil
            && (fixture.state != .scheduled || fixture.kickoff <= Date().addingTimeInterval(15 * 60))
    }

    private var title: String {
        fixture.race == nil ? "\(fixture.home.shortName) v \(fixture.away.shortName)" : fixture.home.name
    }

    // MARK: Menu

    private var menu: some View {
        let best = center.bestGroup(for: fixture)
        let count = center.channelGroups(for: fixture).count
        let watchable = isWatchable
        let chosen = center.leagueChannel(fixture.league).flatMap { id in
            center.channelCandidates(for: fixture.league).first { $0.id == id }?.name
        }
        return VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: title, subtitle: [fixture.league.name,
                                                      LiveTVText.string("livetv.game.channels", "on \(count) channels")]
                .joined(separator: " · "))
            if watchable, let best {
                LiveTVEditOption(title: LiveTVText.string("livetv.sports.watchOn", "Watch on \(best.name)"), symbol: "play.fill",
                                 width: 520, focus: $focus, field: Field.watch) {
                    onWatch(best.primary.channel, center.lineup(for: fixture))
                }
            }
            if fixture.race == nil {
                follow(fixture.home, .followHome)
                follow(fixture.away, .followAway)
            }
            LiveTVEditDivider()
            LiveTVEditOption(title: LiveTVText.string("livetv.game.always", "Always Watch \(fixture.league.name) On…"),
                             subtitle: LiveTVText.string("livetv.game.alwaysSub", "Watch goes straight there for this league"),
                             symbol: "tv", value: chosen ?? LiveTVText.string("livetv.game.ask", "Ask"),
                             width: 520, focus: $focus, field: Field.league) { show(.pick) }
        }
        .frame(width: 520, alignment: .leading)
    }

    private func follow(_ team: SportsTeam, _ field: Field) -> some View {
        let following = center.isFollowing(team, in: fixture.league)
        return LiveTVEditOption(title: following ? LiveTVText.string("livetv.game.unfollow", "Unfollow \(team.name)")
                                    : LiveTVText.string("livetv.game.follow", "Follow \(team.name)"),
                                subtitle: following ? nil : LiveTVText.string("livetv.game.followSub", "In My Teams with its next games"),
                                symbol: following ? "heart.slash" : "heart",
                                width: 520, focus: $focus, field: field) {
            center.toggleFollow(team, in: fixture.league)
        }
    }

    // MARK: Picking the league's channel

    private var picker: some View {
        let candidates = center.channelCandidates(for: fixture.league)
        let chosen = center.leagueChannel(fixture.league)
        return VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: LiveTVText.string("livetv.game.pickTitle", "Always Watch \(fixture.league.name) On"),
                             subtitle: LiveTVText.string("livetv.game.pickSub", "Used by Watch for every game. Where to Watch still lists the rest."))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    choice(title: LiveTVText.string("livetv.game.askEach", "Ask each time"), subtitle: nil, checked: chosen == nil,
                           field: .ask) {
                        Image(systemName: "questionmark").font(.system(size: 18, weight: .bold))
                            .frame(width: 46, height: 46)
                            .background(RoundedRectangle(cornerRadius: 11).fill(LiveTVTokens.Color.white(0.12)))
                    } action: { choose(nil) }
                    ForEach(candidates) { group in
                        choice(title: group.name, subtitle: subtitle(group), checked: chosen == group.id, field: .choice(group.id)) {
                            LiveTVChannelLogo(channel: group.primary.channel, side: 46, cornerRadius: 11, monoSize: 13)
                        } action: { choose(group.id) }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 620)
            .scrollClipDisabled()
        }
        .frame(width: 560, alignment: .leading)
    }

    private func subtitle(_ group: SportsChannelGroup) -> String {
        ([group.country?.code, String(group.primary.channel.number)] + group.badges.map { Optional($0) })
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func choice<Icon: View>(title: String, subtitle: String?, checked: Bool, field: Field,
                                    @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                icon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.liveTV(20, .semibold)).lineLimit(1)
                    if let subtitle { Text(subtitle).font(.liveTV(14)).opacity(0.6).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if checked { Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)) }
            }
            .padding(.horizontal, 18)
            .frame(width: 540, height: 70)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.03, selected: false))
        .focused($focus, equals: field)
    }

    // MARK: Actions

    private func choose(_ groupID: String?) {
        center.setLeagueChannel(groupID, for: fixture.league)
        show(.menu)
    }

    private func show(_ next: Stage) {
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.25)) { stage = next }
        let target: Field
        switch next {
        case .menu: target = isWatchable ? .watch : (fixture.race == nil ? .followHome : .league)
        case .pick: target = center.leagueChannel(fixture.league).map { Field.choice($0) } ?? .ask
        }
        Task { @MainActor in
            await Task.yield()
            focus = target
        }
    }
}
#endif
#if os(tvOS)
/// The hub's hold on a game: the catcher, and the card's cover. Watch runs
/// once the card has gone (one cover at a time).
struct SportsGameHolding: ViewModifier {
    var held: SportsFixture?
    @Binding var card: SportsFixture?
    var onWatch: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onDismiss: () -> Void

    func body(content: Content) -> some View {
        content
            .background {
                LiveTVSelectHoldCatcher(isActive: held != nil && card == nil, onHold: { card = held })
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            .fullScreenCover(item: $card, onDismiss: onDismiss) { fixture in
                SportsGameCard(fixture: fixture, onWatch: { channel, lineup in
                    onWatch(channel, lineup)
                    card = nil
                }, onClose: { card = nil })
                .presentationBackground(.clear)
            }
    }
}
#endif
