#if os(tvOS)
import SwiftUI

/// Every reminder that is set, on all accounts: the showings coming up by
/// day, then the programmes reminded of every time. Selecting one offers to
/// cancel it.
struct IPTVRemindersView: View {
    var onClose: () -> Void

    private enum Item: Hashable { case showing(String), series(String), done }

    private let store = LiveTVReminders.shared
    /// Channels by `LiveTVReminders.channelKey`, for their logos.
    @State private var channels: [String: IPTVChannel] = [:]
    @State private var picked: LiveTVReminder?
    @State private var pickedSeries: IPTVSeriesReminder?
    @FocusState private var focused: Item?

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(LiveTVText.string("livetv.reminders.title", "Reminders"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                    .accessibilityAddTraits(.isHeader)
                Text(LiveTVText.string("livetv.reminders.note", "They show up while you're in the Live TV tab."))
                    .font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.65))
                    .padding(.top, 4)
                    .padding(.bottom, 36)
                if store.reminders.isEmpty && store.series.isEmpty { empty } else { list }
            }
            .padding(.leading, 88)
            .padding(.top, 110)
            .foregroundStyle(.white)
        }
        .onExitCommand(perform: onClose)
        .task {
            await store.refresh()
            await loadChannels()
        }
        .confirmationDialog(picked?.title ?? "", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                            titleVisibility: .visible, presenting: picked) { reminder in
            showingActions(reminder)
        }
        .confirmationDialog(pickedSeries?.title ?? "",
                            isPresented: Binding(get: { pickedSeries != nil }, set: { if !$0 { pickedSeries = nil } }),
                            titleVisibility: .visible, presenting: pickedSeries) { series in
            Button(LiveTVText.string("livetv.reminders.stopSeries", "Stop reminding me"), role: .destructive) { store.stop(series) }
        }
    }

    @ViewBuilder
    private func showingActions(_ reminder: LiveTVReminder) -> some View {
        if let series = store.series.first(where: { $0.covers(reminder) }) {
            Button(LiveTVText.string("livetv.reminders.skip", "Skip this one")) { store.cancel(reminder) }
            Button(LiveTVText.string("livetv.reminders.stopSeries", "Stop reminding me"), role: .destructive) {
                store.stop(series)
            }
        } else {
            Button(LiveTVText.string("livetv.more.cancelReminder", "Cancel reminder"), role: .destructive) {
                store.cancel(reminder)
            }
        }
    }

    // MARK: Lists

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(days, id: \.day) { day in
                    sectionTitle(Self.dayTitle(day.day))
                    ForEach(day.reminders) { showingRow($0) }
                }
                if !store.series.isEmpty {
                    sectionTitle(LiveTVText.string("livetv.reminders.everyTime", "EVERY TIME IT'S ON"))
                    ForEach(store.series) { seriesRow($0) }
                }
            }
            .padding(.bottom, 120)
            .padding(.horizontal, 6)
        }
        .scrollClipDisabled()
        .frame(width: 1200)
    }

    private var days: [(day: Date, reminders: [LiveTVReminder])] {
        let grouped = Dictionary(grouping: store.reminders) { Calendar.current.startOfDay(for: $0.start) }
        return grouped.keys.sorted().map { (day: $0, reminders: grouped[$0, default: []]) }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.liveTV(16, .bold)).tracking(2)
            .foregroundStyle(LiveTVTokens.Color.white(0.6))
            .padding(.leading, 22)
            .padding(.top, 22)
            .accessibilityAddTraits(.isHeader)
    }

    private func showingRow(_ reminder: LiveTVReminder) -> some View {
        row(accountID: reminder.accountID, streamID: reminder.streamID, title: reminder.title,
            detail: channelLine(reminder.accountID, reminder.channelName),
            trailing: LiveTVGuideFormat.range(reminder.start, reminder.stop),
            repeats: reminder.fromSeries == true, item: .showing(reminder.id)) { picked = reminder }
    }

    private func seriesRow(_ series: IPTVSeriesReminder) -> some View {
        let next = store.reminders.first { series.covers($0) }
        return row(accountID: series.accountID, streamID: series.streamID, title: series.title,
                   detail: channelLine(series.accountID, series.channelName),
                   trailing: next.map { Self.nextLabel($0.start) }
                       ?? LiveTVText.string("livetv.reminders.notListed", "Not in the guide yet"),
                   repeats: true, item: .series(series.id)) { pickedSeries = series }
    }

    private func row(accountID: String, streamID: Int, title: String, detail: String, trailing: String, repeats: Bool,
                     item: Item, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 22) {
                if let channel = channels[LiveTVReminders.channelKey(accountID, streamID)] {
                    LiveTVChannelLogo(channel: channel, side: 56, cornerRadius: 12)
                } else {
                    Image(systemName: "bell.fill").font(.system(size: 22, weight: .semibold)).frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.liveTV(23, .semibold)).lineLimit(1)
                    Text(detail).font(.liveTV(18)).opacity(0.65).lineLimit(1)
                }
                Spacer(minLength: 12)
                if repeats {
                    Image(systemName: "repeat").font(.system(size: 18, weight: .bold)).opacity(0.65)
                        .accessibilityLabel(Text(LiveTVText.string("livetv.reminders.repeats", "Every time")))
                }
                Text(trailing).font(.liveTV(20, .semibold).monospacedDigit()).opacity(0.7).lineLimit(1)
            }
            .padding(.horizontal, 22)
            .frame(height: 88)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.02, selected: false))
        .focused($focused, equals: item)
    }

    /// Something to focus, so Back always closes the screen.
    private var empty: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text(LiveTVText.string("livetv.reminders.empty",
                                   "No reminders yet. Hold Select on a programme in the guide, then choose Remind me."))
                .font(.liveTV(24, .medium)).opacity(0.7)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onClose) {
                LiveTVPillLabel(title: LiveTVText.string("livetv.reminders.done", "Back to the guide"), height: 64)
            }
            .buttonStyle(LiveTVFocusStyle(foreground: .white))
            .focused($focused, equals: .done)
        }
        .frame(width: 1100, alignment: .leading)
    }

    // MARK: Text

    private func channelLine(_ accountID: String, _ channelName: String) -> String {
        let accounts = LiveTVAccountStore.shared.accounts
        return [LiveTVChannelStyle.displayName(channelName),
                LivePlayerModel.providerName(accountID: accountID, accounts: accounts)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func dayTitle(_ day: Date) -> String {
        Calendar.current.isDateInTomorrow(day) ? LiveTVText.tomorrow.uppercased() : LiveTVCatchUpView.dayTitle(day)
    }

    /// "Next: Today 21:00", "Next: Mon 7 Dec 21:00".
    static func nextLabel(_ start: Date) -> String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(start) ? LiveTVText.today
            : calendar.isDateInTomorrow(start) ? LiveTVText.tomorrow
            : start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.formattingLocale))
        let when = "\(day) \(LiveTVGuideFormat.clock(start))"
        return LiveTVText.string("livetv.reminders.next", "Next: \(when)")
    }

    private func loadChannels() async {
        var wanted: [String: Set<Int>] = [:]
        for reminder in store.reminders { wanted[reminder.accountID, default: []].insert(reminder.streamID) }
        for series in store.series { wanted[series.accountID, default: []].insert(series.streamID) }
        for (accountID, streamIDs) in wanted {
            let found = (try? await IPTVStore.shared.channels(accountID: accountID, streamIDs: Array(streamIDs))) ?? []
            for channel in found { channels[LiveTVReminders.channelKey(accountID, channel.streamID)] = channel }
        }
    }
}
#endif
