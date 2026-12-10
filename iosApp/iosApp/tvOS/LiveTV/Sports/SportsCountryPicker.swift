#if os(tvOS)
import SwiftUI

/// "Where are you watching from?": asked on the hub's first open (and from
/// its country button). The chosen country's channels come first for every
/// match. The Apple TV's region is suggested; Back keeps the suggestion.
struct SportsCountryPicker: View {
    var initial: SportsCountry
    var onPick: (SportsCountry) -> Void

    @FocusState private var focus: SportsCountry?
    private let columns = Array(repeating: GridItem(.fixed(400), spacing: 24), count: 4)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            VStack(alignment: .leading, spacing: 18) {
                Text(LiveTVText.string("livetv.sports.setup", "SPORTS"))
                    .font(.liveTV(18, .bold)).tracking(1.8).foregroundStyle(LiveTVTokens.Color.white(0.62))
                Text(LiveTVText.string("livetv.sports.whereFrom", "Where are you watching from?"))
                    .font(.liveTV(60, .bold)).tracking(-1.2)
                Text(LiveTVText.string("livetv.sports.whereFromSub",
                                       "Every match lists your country's channels first, then the rest of the world grouped by country. You can change this any time in Settings › Channels."))
                    .font(.liveTV(26)).lineSpacing(8).foregroundStyle(LiveTVTokens.Color.white(0.72))
                    .frame(maxWidth: 1100, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                    ForEach(SportsCountry.allCases) { country in
                        Button { onPick(country) } label: { tile(country) }
                            .buttonStyle(LiveTVFocusStyle(foreground: .white, cornerRadius: 22))
                            .focused($focus, equals: country)
                    }
                }
                .padding(.top, 34)

                HStack(spacing: 12) {
                    Image(systemName: "mappin.and.ellipse").font(.system(size: 20, weight: .semibold))
                    Text(LiveTVText.string("livetv.sports.suggested",
                                           "Suggested from your Apple TV's region: \(SportsCountry.suggested().name)"))
                        .font(.liveTV(21))
                }
                .foregroundStyle(LiveTVTokens.Color.white(0.62))
                .padding(.top, 30)
            }
            .padding(.horizontal, 124)
            .padding(.top, 110)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .defaultFocus($focus, initial)
        .onAppear { focus = initial }
        .onExitCommand { onPick(initial) }
    }

    private func tile(_ country: SportsCountry) -> some View {
        HStack(spacing: 22) {
            Text(verbatim: country.code)
                .font(.liveTV(22, .heavy)).tracking(1)
                .frame(width: 68, height: 68)
                .background(Circle().fill(.quaternary))
            VStack(alignment: .leading, spacing: 6) {
                Text(country.name).font(.liveTV(26, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(verbatim: country.examples).font(.liveTV(17)).opacity(0.68).lineLimit(1)
            }
            Spacer(minLength: 0)
            if country == initial {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 28, weight: .semibold))
            }
        }
        .padding(.horizontal, 26)
        .frame(width: 400, height: 150)
    }
}
#endif
