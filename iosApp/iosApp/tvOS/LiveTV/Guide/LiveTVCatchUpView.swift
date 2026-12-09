#if os(tvOS)
import SwiftUI

/// Catch-up browser: a channel's past programmes still in its archive,
/// grouped by day (Today, Yesterday, Mon 7 Dec…), newest first. Select one
/// to play it from the start.
struct LiveTVCatchUpView: View {
    let channel: LiveTVChannel
    let source: LiveTVGuideSource
    var onPlay: (LiveTVProgramme) -> Void
    var onClose: () -> Void

    @State private var days: [(day: Date, programmes: [LiveTVProgramme])] = []
    @State private var isLoading = true
    @FocusState private var focused: Date?

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 22) {
                    LiveTVChannelLogo(channel: channel, side: 72, cornerRadius: 16, monoSize: 19)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LiveTVText.string("livetv.catchUp.title", "Catch-up"))
                            .font(.liveTV(46, .bold)).tracking(-1)
                        Text(verbatim: "\(channel.number) · \(LiveTVChannelStyle.displayName(channel.name))")
                            .font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.65))
                    }
                }
                .padding(.bottom, 36)
                content
            }
            .padding(.leading, 88)
            .padding(.top, 110)
            .foregroundStyle(.white)
        }
        .onExitCommand(perform: onClose)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ProgressView().tint(.white).frame(width: 1100, height: 300)
        } else if days.isEmpty {
            Text(LiveTVText.string("livetv.catchUp.empty", "Nothing in this channel's archive yet."))
                .font(.liveTV(24, .medium)).opacity(0.7)
                .frame(width: 1100, height: 300)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 34, pinnedViews: []) {
                    ForEach(days, id: \.day) { day in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Self.dayTitle(day.day))
                                .font(.liveTV(16, .bold)).tracking(2)
                                .foregroundStyle(LiveTVTokens.Color.white(0.6))
                                .padding(.leading, 22)
                            ForEach(day.programmes, id: \.start) { programme in
                                row(programme)
                            }
                        }
                    }
                }
                .padding(.bottom, 120)
                .padding(.horizontal, 6)
            }
            .scrollClipDisabled()
            .frame(width: 1200)
            .transition(.opacity)
        }
    }

    private func row(_ programme: LiveTVProgramme) -> some View {
        Button { onPlay(programme) } label: {
            HStack(spacing: 24) {
                Text(LiveTVGuideFormat.range(programme.start, programme.stop))
                    .font(.liveTV(20, .semibold).monospacedDigit())
                    .opacity(0.7)
                    .frame(width: 170, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(programme.title).font(.liveTV(23, .semibold)).lineLimit(1)
                    if let description = programme.description {
                        Text(description).font(.liveTV(17)).opacity(0.6).lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).opacity(0.6)
            }
            .padding(.horizontal, 22)
            .frame(height: 84)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.02, selected: false))
        .focused($focused, equals: programme.start)
    }

    private func load() async {
        let now = Date()
        let listings = await source.archiveListings(for: channel, now: now)
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: listings) { calendar.startOfDay(for: $0.start) }
        withAnimation(LiveTVTokens.crossfade) {
            days = grouped.keys.sorted(by: >).map { day in
                (day: day, programmes: grouped[day, default: []].sorted { $0.start > $1.start })
            }
            isLoading = false
        }
        focused = days.first?.programmes.first?.start
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return LiveTVText.today.uppercased() }
        if calendar.isDateInYesterday(day) { return LiveTVText.yesterday.uppercased() }
        return day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)
            .locale(AppLanguage.formattingLocale)).uppercased()
    }
}
#endif
