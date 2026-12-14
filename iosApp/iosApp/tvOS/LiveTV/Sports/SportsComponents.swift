#if os(tvOS)
import NukeUI
import SwiftUI

extension SportsTeam {
    var color: Color { Color(liveTVHex: colorHex ?? "2a3340") }

    /// White or near-black, whichever reads on `color`.
    var textOnColor: Color {
        let hex = colorHex ?? "2a3340"
        let value = UInt32(hex, radix: 16) ?? 0
        let r = Double((value >> 16) & 0xFF) / 255, g = Double((value >> 8) & 0xFF) / 255, b = Double(value & 0xFF) / 255
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.62 ? Color(liveTVHex: "111111") : .white
    }
}

/// A team's crest: the club's logo on its colour, or its short name when
/// there is no logo (or it hasn't arrived yet).
struct SportsCrest: View {
    var team: SportsTeam
    var size: CGFloat
    var ringed = false

    var body: some View {
        ZStack {
            Circle().fill(team.color)
            Text(verbatim: team.abbreviation)
                .font(.liveTV(size * 0.27, .heavy))
                .foregroundStyle(team.textOnColor)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, size * 0.08)
            if let url = team.logoURL.flatMap(URL.init(string:)) {
                LazyImage(request: LiveTVImages.request(url, side: size * 0.74),
                          transaction: Transaction(animation: LiveTVTokens.crossfade)) { state in
                    if let image = state.image {
                        image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .padding(size * 0.13)
                            .background(Circle().fill(Color.white.opacity(0.92)))
                    }
                }
                .pipeline(LiveTVImages.pipeline)
                .onDisappear(.cancel)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(ringed ? 0.9 : 0), lineWidth: 3))
        .accessibilityHidden(true)
    }
}

/// `UK`, `US`: a small filled mark in the current text colour.
struct SportsCountryChip: View {
    var country: SportsCountry?
    var size: CGFloat = 12

    var body: some View {
        Text(verbatim: country?.code ?? "··")
            .font(.liveTV(size, .bold))
            .tracking(1)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.25)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary))
    }
}

/// LIVE · 67', FT, or the kick-off time.
struct SportsStatusLabel: View {
    var fixture: SportsFixture
    var size: CGFloat = 26

    var body: some View {
        switch fixture.state {
        case .live:
            HStack(spacing: 8) {
                Circle().fill(LiveTVTokens.Color.live).frame(width: size * 0.34, height: size * 0.34)
                Text(verbatim: fixture.statusText ?? LiveTVText.live)
                    .font(.liveTV(size * 0.85, .bold).monospacedDigit())
                    .foregroundStyle(LiveTVTokens.Color.live)
            }
        case .finished:
            Text(verbatim: fixture.statusText ?? "FT").font(.liveTV(size, .bold)).opacity(0.7)
        case .postponed:
            Text(LiveTVText.string("livetv.sports.postponed", "Postponed")).font(.liveTV(size * 0.8, .bold)).opacity(0.7)
        case .scheduled:
            Text(verbatim: LiveTVGuideFormat.clock(fixture.kickoff)).font(.liveTV(size, .bold).monospacedDigit())
        }
    }
}

enum SportsFormat {
    /// "Saturday 12 December".
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(AppLanguage.formattingLocale))
    }

    /// "Today 15:00", "Sun 20:00".
    static func kickoff(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let time = LiveTVGuideFormat.clock(date)
        if calendar.isDate(date, inSameDayAs: now) { return "\(LiveTVText.today) \(time)" }
        if calendar.isDateInTomorrow(date) { return "\(LiveTVText.tomorrow) \(time)" }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).locale(AppLanguage.formattingLocale))) \(time)"
    }

    /// "UFC 310 · Flyweight", the card's name and its main event's division.
    static func fightLine(_ fight: SportsFight) -> String {
        ([fight.event] + [fight.weightClass].compactMap { $0 }).joined(separator: " · ")
    }

    /// Over a match page: the competition (for a fight card, the event and
    /// division) and the venue.
    static func competitionLine(_ fixture: SportsFixture) -> String {
        ([fixture.fight.map(fightLine) ?? fixture.league.name] + [fixture.venue].compactMap { $0 }).joined(separator: " · ")
    }

    static func score(_ fixture: SportsFixture, hidden: Bool) -> (home: String, away: String)? {
        guard fixture.hasScore, !hidden else { return nil }
        // A fight card has no running score: "W" and "L" once the main
        // event is decided, nothing before.
        if fixture.fight != nil {
            guard let home = fixture.homeScore, let away = fixture.awayScore else { return nil }
            return (home, away)
        }
        return (fixture.homeScore ?? "0", fixture.awayScore ?? "0")
    }
}

/// A fixture card in the hub's rows (320 × 206): time and competition,
/// both teams (with the score once it starts), and the channel to watch it
/// on in the viewer's country. Drawn in the current text colour, so it
/// reads unfocused and in any selection colour when focused.
struct SportsFixtureCardLabel: View {
    var fixture: SportsFixture
    var best: SportsChannelGroup?
    var otherCount: Int
    var hideScores: Bool
    /// A followed team plays (★ by the competition).
    var starred = false

    static let size = CGSize(width: 320, height: 206)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SportsStatusLabel(fixture: fixture, size: 24)
                Spacer(minLength: 8)
                if starred { SportsStar(size: 16) }
                Text(verbatim: fixture.league.name.uppercased())
                    .font(.liveTV(14, .bold)).tracking(1.2).opacity(0.62).lineLimit(1)
            }
            .frame(height: 30)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(fixture.lines(hideScores: hideScores), id: \.self) { line in
                    SportsFixtureLineView(line: line, crest: 36, font: .liveTV(22, .semibold),
                                          trailingFont: .liveTV(24, .bold))
                }
            }
            HStack(spacing: 10) {
                if let best {
                    SportsCountryChip(country: best.country)
                    LiveTVScrollingText(text: best.name, font: .liveTV(18, .medium)).opacity(0.85)
                    Spacer(minLength: 4)
                    if otherCount > 0 {
                        Text(verbatim: "+\(otherCount)").font(.liveTV(18)).opacity(0.6)
                    }
                } else {
                    Text(LiveTVText.string("livetv.sports.notInGuide", "Not in your guide yet"))
                        .font(.liveTV(17)).opacity(0.55).lineLimit(1)
                }
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

}

/// One line of a fixture (`SportsFixture.lines`): crest, name and score; for
/// a race's session line a chequered flag, the session and the leader.
struct SportsFixtureLineView: View {
    var line: SportsFixtureLine
    var crest: CGFloat
    var font: Font
    var trailingFont: Font

    var body: some View {
        HStack(spacing: crest * 0.33) {
            if let team = line.team {
                SportsCrest(team: team, size: crest)
            } else {
                Image(systemName: "flag.checkered")
                    .font(.system(size: crest * 0.48, weight: .bold))
                    .frame(width: crest, height: crest)
                    .opacity(0.8)
                    .accessibilityHidden(true)
            }
            Text(verbatim: line.text).font(font).lineLimit(1)
            Spacer(minLength: 4)
            if let trailing = line.trailing {
                Text(verbatim: trailing).font(trailingFont.monospacedDigit()).lineLimit(1)
            }
        }
    }
}

/// A race session's top three ("1  M. Verstappen"), for the hero and Where
/// to watch.
struct SportsPodium: View {
    var leaders: [String]
    var size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.35) {
            ForEach(Array(leaders.prefix(3).enumerated()), id: \.offset) { index, name in
                HStack(spacing: size * 0.6) {
                    Text(verbatim: "\(index + 1)").font(.liveTV(size, .heavy).monospacedDigit()).opacity(0.7)
                        .frame(width: size * 0.9, alignment: .trailing)
                    Text(verbatim: name).font(.liveTV(size, .bold)).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The scoreline over video in the player: both crests, the score (or
/// "v" with scores hidden) and the clock; for a race, the Grand Prix, the
/// session and the leader.
struct SportsScoreChip: View {
    var fixture: SportsFixture
    var hideScores: Bool

    var body: some View {
        let score = SportsFormat.score(fixture, hidden: hideScores)
        HStack(spacing: 14) {
            if let race = fixture.race {
                SportsCrest(team: fixture.home, size: 36)
                Text(verbatim: "\(race.grandPrix) · \(race.sessionName)").font(.liveTV(24, .bold))
                if !hideScores, let leader = race.leaders.first {
                    Text(verbatim: "P1 \(leader)").font(.liveTV(22, .semibold)).opacity(0.85)
                }
            } else {
                SportsCrest(team: fixture.home, size: 36)
                Text(verbatim: score.map { "\($0.home) – \($0.away)" } ?? "v")
                    .font(.liveTV(28, .heavy).monospacedDigit())
                SportsCrest(team: fixture.away, size: 36)
            }
            if let status = fixture.statusText {
                HStack(spacing: 6) {
                    Circle().fill(LiveTVTokens.Color.live).frame(width: 8, height: 8)
                    Text(verbatim: status).font(.liveTV(18, .bold).monospacedDigit())
                        .foregroundStyle(LiveTVTokens.Color.live)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, 20)
        .frame(height: 56)
        .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.74)))
        .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
#endif
