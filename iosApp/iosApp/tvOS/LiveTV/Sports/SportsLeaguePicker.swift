#if os(tvOS)
import SwiftUI

/// Which leagues Sports shows, a switch each, grouped by sport. Opened
/// from Leagues in the hub's league row and from Settings › Sports. A
/// hidden league is left out of the hub, the player's score chip and Live
/// games, and its fixtures aren't asked for.
struct SportsLeaguePicker: View {
    var onDone: () -> Void

    private let center = SportsCenter.shared
    @FocusState private var focused: SportsLeague?

    /// The leagues by sport, in the hub's order.
    private var sports: [(name: String, leagues: [SportsLeague])] { Self.grouped(SportsLeague.allCases) }

    /// Each sport once, in the order its first league comes, with all its
    /// leagues. Grouping only neighbours made a second "Basketball" when
    /// College Basketball came after the NFL and NHL; two sections with one
    /// id, and SwiftUI drew College Basketball nowhere.
    static func grouped(_ leagues: [SportsLeague]) -> [(name: String, leagues: [SportsLeague])] {
        var out: [(name: String, leagues: [SportsLeague])] = []
        for league in leagues {
            if let index = out.firstIndex(where: { $0.name == league.sport }) {
                out[index].leagues.append(league)
            } else {
                out.append((league.sport, [league]))
            }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text(LiveTVText.string("livetv.sports.leaguesTitle", "Leagues"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                Text(LiveTVText.string("livetv.sports.leaguesSub",
                                       "Turn off what you don't follow: it's hidden from Sports and the player, and not updated."))
                    .font(.liveTV(21)).opacity(0.65)
                    .padding(.bottom, 12)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(sports, id: \.name) { sport in
                            Text(verbatim: sport.name.uppercased())
                                .font(.liveTV(16, .bold)).tracking(1.6).opacity(0.55)
                                .padding(.horizontal, 24)
                                .padding(.top, 22)
                                .padding(.bottom, 6)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(sport.leagues) { league in
                                row(league)
                            }
                        }
                    }
                    .padding(6)
                    .padding(.bottom, 80)
                }
                .frame(width: 1100)
            }
            .padding(.leading, 88)
            .padding(.top, 120)
            .foregroundStyle(.white)
        }
        .onExitCommand(perform: onDone)
        .onAppear { focused = SportsLeague.allCases.first }
    }

    private func row(_ league: SportsLeague) -> some View {
        let on = !center.hiddenLeagues.contains(league)
        return Button { toggle(league) } label: {
            HStack {
                Text(verbatim: league.name).font(.liveTV(22, .medium)).lineLimit(1)
                Spacer()
                LiveTVSwitch(isOn: on)
            }
            .padding(.horizontal, 24)
            .frame(height: 64)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
        .focused($focused, equals: league)
        .accessibilityValue(on ? LiveTVText.string("livetv.sports.leagueShown", "Shown")
                            : LiveTVText.string("livetv.sports.leagueHidden", "Hidden"))
    }

    private func toggle(_ league: SportsLeague) {
        var hidden = center.hiddenLeagues
        if hidden.contains(league) { hidden.remove(league) } else { hidden.insert(league) }
        center.hiddenLeagues = hidden
    }
}
#endif
