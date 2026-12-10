#if os(tvOS)
import SwiftUI

/// The player's Live games: the other games on now (and the rest of
/// today's), each on its best channel in the viewer's country. Select
/// switches to it; Up/Down in the player then moves between the channels
/// showing that game. Over video, so in the player's own colours (white
/// focus), like the player's other panels.
struct SportsLiveGamesPanel: View {
    var playing: LiveTVChannel
    var onPick: (LiveTVChannel, [LiveTVChannel]) -> Void
    var onClose: () -> Void

    private let center = SportsCenter.shared
    @FocusState private var focus: String?

    var body: some View {
        let games = center.gamesToSwitchTo(from: playing)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(LiveTVText.string("livetv.sports.otherGames", "OTHER GAMES"))
                    .font(.liveTV(14, .bold)).tracking(1.8).opacity(0.72)
                Spacer()
                if let country = center.country {
                    Text(LiveTVText.string("livetv.sports.countryChannels", "\(country.code) CHANNELS"))
                        .font(.liveTV(14, .bold)).tracking(1.8).opacity(0.55)
                }
            }
            if games.isEmpty {
                Text(LiveTVText.string("livetv.sports.noOtherGames", "No other games on right now."))
                    .font(.liveTV(20)).opacity(0.75)
                    .padding(.vertical, 20)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(games) { fixture in
                        if let best = center.bestGroup(for: fixture) {
                            Button { onPick(best.primary.channel, center.lineup(for: fixture)) } label: {
                                card(fixture, best)
                            }
                            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.06), foreground: .white,
                                                          cornerRadius: 18, themed: false))
                            .focused($focus, equals: fixture.id)
                        }
                    }
                }
                .padding(12)
            }
            .scrollClipDisabled()
            .padding(-12)
            Text(LiveTVText.string("livetv.sports.switchHint", "Select to switch · Up and Down then move between its channels"))
                .font(.liveTV(15)).opacity(0.6)
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: 440)
        .frame(maxHeight: 900, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.74))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        )
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
        .focusSection()
        .onAppear { focus = games.first?.id }
        .onExitCommand { onClose() }
    }

    private func card(_ fixture: SportsFixture, _ best: SportsChannelGroup) -> some View {
        let score = SportsFormat.score(fixture, hidden: center.hideScores)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: fixture.league.name.uppercased()).font(.liveTV(13, .bold)).tracking(1.3).opacity(0.7)
                Spacer()
                SportsStatusLabel(fixture: fixture, size: 17)
            }
            line(fixture.home, score?.home)
            line(fixture.away, score?.away)
            HStack(spacing: 8) {
                SportsCountryChip(country: best.country, size: 11)
                Text(best.name).font(.liveTV(15)).opacity(0.7).lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(width: 392, alignment: .leading)
    }

    private func line(_ team: SportsTeam, _ score: String?) -> some View {
        HStack(spacing: 10) {
            SportsCrest(team: team, size: 28)
            Text(team.shortName).font(.liveTV(20, .semibold)).lineLimit(1)
            Spacer()
            if let score { Text(verbatim: score).font(.liveTV(22, .bold).monospacedDigit()) }
        }
    }
}
#endif
