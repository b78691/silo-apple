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

    var id: String { Self.id(accountID: accountID, streamID: streamID, start: start) }

    static func id(accountID: String, streamID: Int, start: Date) -> String {
        "\(accountID)#\(streamID)#\(Int(start.timeIntervalSince1970))"
    }
}

/// Reminders for upcoming programmes. While Live TV is open, a reminder
/// comes due when its programme starts and the guide or the player shows it
/// ("Starting now… Watch"). Kept in the Live TV defaults suite; ones whose
/// programme has ended are dropped.
@MainActor
@Observable
final class LiveTVReminders {
    static let shared = LiveTVReminders()

    private(set) var reminders: [LiveTVReminder] = []
    /// The reminder to announce now (cleared once answered).
    private(set) var due: LiveTVReminder?

    /// Announced this long before the start (a few seconds to tune in).
    static let lead: TimeInterval = 30
    /// Still announced this long after the start (Live TV opened late).
    static let grace: TimeInterval = 5 * 60

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key = "livetv.reminders"
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private let now: () -> Date

    init(settings: LiveTVSettings = .shared, now: @escaping () -> Date = { Date() }) {
        defaults = settings.defaults
        self.now = now
        if let data = defaults.data(forKey: key),
           let stored = try? JSONDecoder().decode([LiveTVReminder].self, from: data) {
            reminders = stored.filter { $0.stop > now() }
        }
    }

    /// Reads the reminders again after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        due = nil
        if let data = defaults.data(forKey: key),
           let stored = try? JSONDecoder().decode([LiveTVReminder].self, from: data) {
            reminders = stored.filter { $0.stop > now() }
        } else {
            reminders = []
        }
    }

    func isSet(accountID: String, streamID: Int, start: Date) -> Bool {
        let id = LiveTVReminder.id(accountID: accountID, streamID: streamID, start: start)
        return reminders.contains { $0.id == id }
    }

    /// Sets or clears the reminder for an upcoming programme.
    func toggle(channel: LiveTVChannel, programme: LiveTVProgramme) {
        let id = LiveTVReminder.id(accountID: channel.accountID, streamID: channel.streamID, start: programme.start)
        if reminders.contains(where: { $0.id == id }) {
            reminders.removeAll { $0.id == id }
        } else {
            guard programme.start > now() else { return }
            reminders.append(LiveTVReminder(accountID: channel.accountID, streamID: channel.streamID,
                                            channelName: channel.name, title: programme.title,
                                            start: programme.start, stop: programme.stop))
            reminders.sort { $0.start < $1.start }
        }
        save()
        startClock()
    }

    /// The announcement was answered (Watch or Dismiss).
    func dismissDue() { due = nil }

    /// Checks every 10 seconds while reminders are pending; stops when none are.
    func startClock() {
        guard clock == nil, !reminders.isEmpty else { return }
        clock = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.check()
                if self.reminders.isEmpty { self.clock = nil; return }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    /// Makes the next starting programme due (one at a time) and drops ended ones.
    func check() {
        let at = now()
        let before = reminders.count
        reminders.removeAll { $0.stop <= at || $0.start < at - Self.grace }
        if due == nil, let next = reminders.first(where: { $0.start <= at + Self.lead }) {
            due = next
            reminders.removeAll { $0.id == next.id }
        }
        if reminders.count != before { save() }
    }

    func removeAccount(_ accountID: String) {
        reminders.removeAll { $0.accountID == accountID }
        if due?.accountID == accountID { due = nil }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(reminders) { defaults.set(data, forKey: key) }
    }
}
#endif
