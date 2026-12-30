#if os(tvOS)
import Foundation
import Observation

/// A programme the user asked to be reminded of.
struct LiveTVReminder: Codable, Hashable, Identifiable, Sendable {
    var accountID: String
    var streamID: Int
    var channelName: String
    var title: String
    var start: Date
    var stop: Date
    /// Set by a series reminder, not by hand for this one showing. (Optional:
    /// reminders saved before series existed don't have it.)
    var fromSeries: Bool?

    var id: String { Self.id(accountID: accountID, streamID: streamID, start: start) }

    static func id(accountID: String, streamID: Int, start: Date) -> String {
        "\(accountID)#\(streamID)#\(Int(start.timeIntervalSince1970))"
    }
}

/// "Remind me every time": every showing of a title on one channel.
struct IPTVSeriesReminder: Codable, Hashable, Identifiable, Sendable {
    var accountID: String
    var streamID: Int
    var channelName: String
    var title: String

    var id: String { "\(accountID)#\(streamID)#\(Self.key(title))" }

    private static let episode = try! NSRegularExpression(
        pattern: #"[\s,:(\[\-–]*\bS\d{1,2}\s*,?\s*Ep?\d{1,4}\b.*$"#, options: .caseInsensitive)

    /// The programme's name without what changes from one showing to the
    /// next: the New and Live markers, and "S2 E5" with whatever follows.
    static func name(_ title: String) -> String {
        let plain = LiveTVProgrammeFlags.strippingMarkers(from: title, flags: .from(title: title))
        let name = episode.stringByReplacingMatches(in: plain, range: NSRange(plain.startIndex..., in: plain), withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? plain : name
    }

    static func key(_ title: String) -> String {
        name(title).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    func covers(_ reminder: LiveTVReminder) -> Bool {
        reminder.accountID == accountID && reminder.streamID == streamID && Self.key(reminder.title) == Self.key(title)
    }
}

/// Reminders for upcoming programmes. They belong to the Live TV tab: while
/// it is open, a reminder comes due when its programme starts and the guide
/// or the player shows it ("Starting now… Watch"). Nothing runs, and nothing
/// is shown, anywhere else in Silo. Kept in the Live TV defaults suite; ones
/// whose programme has ended are dropped.
///
/// `refresh` checks them against the cached guide: a programme that moved
/// takes its reminder with it, and each series gets its new showings.
@MainActor
@Observable
final class LiveTVReminders {
    static let shared = LiveTVReminders()

    private(set) var reminders: [LiveTVReminder] = []
    private(set) var series: [IPTVSeriesReminder] = []
    /// The reminder to announce now (cleared once answered).
    private(set) var due: LiveTVReminder?

    /// Announced this long before the start (a few seconds to tune in).
    nonisolated static let lead: TimeInterval = 30
    /// Still announced this long after the start (Live TV opened late).
    nonisolated static let grace: TimeInterval = 5 * 60
    /// A programme found this far from where it was has moved; further off
    /// it is another showing.
    nonisolated static let movedWithin: TimeInterval = 3 * 3600
    /// Showings this close together count as one (a double bill).
    nonisolated static let backToBack: TimeInterval = 10 * 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key = "livetv.reminders"
    @ObservationIgnored private let seriesKey = "livetv.seriesReminders"
    @ObservationIgnored private let skippedKey = "livetv.skippedReminders"
    /// Showings not to set again for a series (already announced, or
    /// cancelled one by one), with when each ends.
    @ObservationIgnored private var skipped: [String: Date] = [:]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var clock: Task<Void, Never>?
    /// The Live TV tab is open: the clock may run.
    @ObservationIgnored private var isOpen = false

    init(settings: IPTVSettings = .shared, now: @escaping () -> Date = { Date() }) {
        defaults = settings.defaults
        self.now = now
        load()
    }

    private func load() {
        func stored<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        let at = now()
        reminders = (stored([LiveTVReminder].self, key) ?? []).filter { $0.stop > at }
        series = stored([IPTVSeriesReminder].self, seriesKey) ?? []
        skipped = (stored([String: Date].self, skippedKey) ?? [:]).filter { $0.value > at }
    }

    /// Reads the reminders again after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        due = nil
        load()
        if isOpen { Task { await refresh() } }
    }

    // MARK: One showing

    /// Asked for every upcoming cell the guide draws, so no ids are built.
    func isSet(accountID: String, streamID: Int, start: Date) -> Bool {
        reminders.contains {
            $0.streamID == streamID && abs($0.start.timeIntervalSince(start)) < 1 && $0.accountID == accountID
        }
    }

    /// Sets or clears the reminder for an upcoming programme.
    func toggle(channel: IPTVChannel, programme: LiveTVProgramme) {
        if let set = reminders.first(where: {
            $0.id == LiveTVReminder.id(accountID: channel.accountID, streamID: channel.streamID, start: programme.start)
        }) {
            cancel(set)
        } else {
            guard programme.start > now() else { return }
            let reminder = LiveTVReminder(accountID: channel.accountID, streamID: channel.streamID,
                                          channelName: channel.name, title: programme.title,
                                          start: programme.start, stop: programme.stop)
            skipped[reminder.id] = nil
            reminders.append(reminder)
            reminders.sort { $0.start < $1.start }
            save()
            runClock()
        }
    }

    /// Cancels one showing; a series it belongs to goes on with the next.
    func cancel(_ reminder: LiveTVReminder) {
        reminders.removeAll { $0.id == reminder.id }
        skipped[reminder.id] = reminder.stop
        save()
    }

    // MARK: Every showing

    func isSeriesSet(channel: IPTVChannel, programme: LiveTVProgramme) -> Bool {
        // The common case, for a menu built on every redraw.
        guard !series.isEmpty else { return false }
        return series.contains { $0.id == Self.series(channel, programme).id }
    }

    /// Reminds of every showing of the programme on this channel, or stops.
    /// `refresh` then sets the ones in the guide.
    func toggleSeries(channel: IPTVChannel, programme: LiveTVProgramme) {
        let wanted = Self.series(channel, programme)
        if let set = series.first(where: { $0.id == wanted.id }) {
            stop(set)
        } else {
            series.append(wanted)
            save()
        }
    }

    /// Ends a series and the reminders it set.
    func stop(_ ended: IPTVSeriesReminder) {
        series.removeAll { $0.id == ended.id }
        reminders.removeAll { $0.fromSeries == true && ended.covers($0) }
        save()
    }

    private static func series(_ channel: IPTVChannel, _ programme: LiveTVProgramme) -> IPTVSeriesReminder {
        IPTVSeriesReminder(accountID: channel.accountID, streamID: channel.streamID, channelName: channel.name,
                           title: IPTVSeriesReminder.name(programme.title))
    }

    // MARK: Following the guide

    /// Checks the reminders against the cached guide (no request is made):
    /// as Live TV opens, when a new guide lands, and when a series is set.
    func refresh(store: IPTVStore = .shared) async {
        var wanted: [String: Set<Int>] = [:]
        for reminder in reminders { wanted[reminder.accountID, default: []].insert(reminder.streamID) }
        for item in series { wanted[item.accountID, default: []].insert(item.streamID) }
        guard !wanted.isEmpty else { return }
        let from = now()
        var listings: [String: [LiveTVProgramme]] = [:]
        for (accountID, streamIDs) in wanted {
            guard let channels = try? await store.channels(accountID: accountID, streamIDs: Array(streamIDs)),
                  let found = try? await store.programmes(accountID: accountID, channelKeys: channels.map(\.guideKey),
                                                          from: from, to: from.addingTimeInterval(14 * 86_400))
            else { continue }
            for channel in channels {
                listings[Self.channelKey(accountID, channel.streamID)] = found[channel.guideKey]
            }
        }
        guard !Task.isCancelled else { return }
        // From the reminders as they are now: some may have changed meanwhile.
        let planned = Self.plan(reminders: reminders, series: series, skipped: Set(skipped.keys), listings: listings, now: now())
        if planned != reminders {
            reminders = planned
            save()
        }
        runClock()
    }

    nonisolated static func channelKey(_ accountID: String, _ streamID: Int) -> String { "\(accountID)#\(streamID)" }

    /// The reminders the guide calls for. A channel with no listings keeps
    /// what it has: its guide may only be missing for now.
    nonisolated static func plan(reminders: [LiveTVReminder], series: [IPTVSeriesReminder], skipped: Set<String>,
                                 listings: [String: [LiveTVProgramme]], now: Date) -> [LiveTVReminder] {
        var result: [LiveTVReminder] = []
        var ids = Set<String>()
        func add(_ reminder: LiveTVReminder) {
            if ids.insert(reminder.id).inserted { result.append(reminder) }
        }
        func showings(_ accountID: String, _ streamID: Int, _ title: String) -> [LiveTVProgramme]? {
            guard let list = listings[channelKey(accountID, streamID)], !list.isEmpty else { return nil }
            let key = IPTVSeriesReminder.key(title)
            return list.filter { IPTVSeriesReminder.key($0.title) == key }.sorted { $0.start < $1.start }
        }

        for reminder in reminders where reminder.fromSeries != true {
            var reminder = reminder
            if let same = showings(reminder.accountID, reminder.streamID, reminder.title) {
                func distance(_ p: LiveTVProgramme) -> TimeInterval { abs(p.start.timeIntervalSince(reminder.start)) }
                if let nearest = same.filter({ $0.start > now.addingTimeInterval(-grace) })
                    .min(by: { distance($0) < distance($1) }), distance(nearest) <= movedWithin {
                    reminder.start = nearest.start
                    reminder.stop = nearest.stop
                }
            }
            add(reminder)
        }
        for item in series {
            guard let same = showings(item.accountID, item.streamID, item.title) else {
                reminders.filter { $0.fromSeries == true && item.covers($0) }.forEach(add)
                continue
            }
            var previousStop: Date?
            for showing in same {
                defer { previousStop = showing.stop }
                if let previousStop, showing.start.timeIntervalSince(previousStop) < backToBack { continue }
                guard showing.start > now else { continue }
                let reminder = LiveTVReminder(accountID: item.accountID, streamID: item.streamID,
                                              channelName: item.channelName, title: showing.title,
                                              start: showing.start, stop: showing.stop, fromSeries: true)
                if !skipped.contains(reminder.id) { add(reminder) }
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    // MARK: Coming due

    /// The announcement was answered (Watch or Dismiss).
    func dismissDue() { due = nil }

    /// The Live TV tab opened: catches up with the guide, then announces
    /// reminders as they come due.
    func startClock() {
        isOpen = true
        Task { await refresh() }
    }

    /// Checks every 10 seconds while reminders are pending; stops when none are.
    private func runClock() {
        guard isOpen, clock == nil, !reminders.isEmpty else { return }
        clock = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.check()
                if self.reminders.isEmpty, self.due == nil { self.clock = nil; return }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    /// The Live TV tab was left: nothing is checked or announced until it is
    /// opened again (which still announces what began in the last minutes).
    func stopClock() {
        isOpen = false
        clock?.cancel()
        clock = nil
        due = nil
    }

    /// Makes the next starting programme due (one at a time) and drops ended ones.
    func check() {
        let at = now()
        // "Starting now" is no longer true.
        if let waiting = due, waiting.stop <= at || waiting.start < at - Self.grace { due = nil }
        let before = reminders.count
        reminders.removeAll { $0.stop <= at || $0.start < at - Self.grace }
        if due == nil, let next = reminders.first(where: { $0.start <= at + Self.lead }) {
            due = next
            reminders.removeAll { $0.id == next.id }
            // A refresh in the seconds before it starts mustn't set it again.
            skipped[next.id] = next.stop
        }
        if reminders.count != before { save() }
    }

    func removeAccount(_ accountID: String) {
        reminders.removeAll { $0.accountID == accountID }
        series.removeAll { $0.accountID == accountID }
        if due?.accountID == accountID { due = nil }
        save()
    }

    private func save() {
        let at = now()
        skipped = skipped.filter { $0.value > at }
        func store(_ value: some Encodable, _ key: String) {
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
        }
        store(reminders, key)
        store(series, seriesKey)
        store(skipped, skippedKey)
    }
}
#endif
