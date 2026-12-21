#if os(tvOS)
import Observation
import SwiftUI

/// Connections in use on each provider, for the player's top-left corner
/// while its controls are up: the provider's own count (`active_cons`, every
/// device on the login) against its limit, and how many are this Apple TV's.
///
/// Asks each provider only while the controls are up: when they show, then
/// every `providerInterval` while they stay. This Apple TV's own count is
/// read every `tick` (it costs nothing), and a change in it asks the
/// provider again soon. Hidden controls ask nothing.
///
/// A provider goes on counting a stream for a while after it has closed, so
/// its figure can read high with nothing playing. Streams this Apple TV has
/// just closed are counted apart ("3 clearing") rather than passed off as in
/// use. The figure shown is never an old one: each provider is asked on its
/// own, outside the queue its guide download waits in (one slow provider, or
/// a guide refresh, used to freeze every line at its last figure), and a
/// figure older than `staleAfter` isn't shown at all.
@MainActor @Observable
final class LiveConnectionsMonitor {
    struct Entry: Identifiable, Equatable {
        var id: String
        var name: String
        /// The provider's count, every device (nil: it doesn't say).
        var active: Int?
        var max: Int?
        /// Streams this Apple TV holds on the login.
        var here: Int
        /// Streams it has just closed that the provider still counts.
        var clearing = 0
    }

    /// This Apple TV's own count: read this often.
    static let tick: Duration = .seconds(1)
    /// The provider's count: asked this often while the controls stay up.
    static let providerInterval: TimeInterval = 5
    /// A provider's count older than this is no longer shown.
    static let staleAfter: TimeInterval = 15
    /// After this Apple TV's count changes, the provider is asked again this
    /// soon (it takes a moment to see a stream open or close).
    static let afterChange: TimeInterval = 2

    private(set) var entries: [Entry] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// What each provider last said, shared by every player, so showing and
    /// hiding the controls doesn't ask again each time.
    private static var answers: [String: (active: Int?, at: Date)] = [:]
    private static var limits: [String: Int] = [:]
    /// When each provider was last asked, answered or not.
    private static var lastAsked: [String: Date] = [:]
    private static var asking: Set<String> = []

    /// Starts asking; the playing account's entry comes first.
    func start(playingAccountID: String) {
        task?.cancel()
        task = Task { [weak self] in
            var lastHere: [String: Int] = [:]
            while !Task.isCancelled {
                guard let self else { return }
                lastHere = await self.refresh(playingAccountID: playingAccountID, lastHere: lastHere)
                try? await Task.sleep(for: Self.tick)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// One pass: every account's own count, with what its provider last said
    /// (asking again when that is due, without waiting for the answer).
    /// Returns the own counts, to see changes on the next pass.
    private func refresh(playingAccountID: String, lastHere: [String: Int]) async -> [String: Int] {
        var next: [Entry] = []
        var hereNow: [String: Int] = [:]
        for account in LiveTVAccountStore.shared.accounts {
            let id = account.id
            let here = await LiveTVConnectionBudget.shared.activeCount(accountID: id)
            let closed = await LiveTVConnectionBudget.shared.recentlyClosed(accountID: id)
            hereNow[id] = here
            if let last = lastHere[id], last != here, let asked = Self.lastAsked[id] {
                // Ask again `afterChange` from now, not straight away.
                Self.lastAsked[id] = min(asked, Date().addingTimeInterval(Self.afterChange - Self.providerInterval))
            }
            Self.askIfDue(account)
            let answer = Self.answers[id].flatMap { Date().timeIntervalSince($0.at) < Self.staleAfter ? $0 : nil }
            next.append(Entry(id: id, name: account.name, active: answer?.active, max: Self.limits[id], here: here,
                              clearing: Self.clearing(active: answer?.active, here: here, closed: closed)))
        }
        guard !Task.isCancelled else { return hereNow }
        let ordered = Self.ordered(next, playing: playingAccountID)
        if entries != ordered { entries = ordered }
        return hereNow
    }

    /// How many of the provider's `active` are streams this Apple TV has
    /// closed: no more than it closed lately, nor than it doesn't hold open.
    nonisolated static func clearing(active: Int?, here: Int, closed: Int) -> Int {
        guard let active else { return 0 }
        return min(closed, max(active - here, 0))
    }

    /// The playing account first, then the rest as in Settings.
    nonisolated static func ordered(_ entries: [Entry], playing: String) -> [Entry] {
        entries.filter { $0.id == playing } + entries.filter { $0.id != playing }
    }

    /// The provider's count for one account, every device, asked now (nil: it
    /// doesn't say, or can't be reached). For the guide's preview, which asks
    /// only when it needs to know whether closed streams have gone.
    static func providerActive(accountID: String) async -> Int? {
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == accountID }) else { return nil }
        return await ask(account)
    }

    private static func askIfDue(_ account: LiveTVAccount) {
        let id = account.id
        if let asked = lastAsked[id], Date().timeIntervalSince(asked) < providerInterval { return }
        guard asking.insert(id).inserted else { return }
        Task {
            _ = await ask(account)
            asking.remove(id)
        }
    }

    /// One account request, tried once, by a client of its own: the shared
    /// one runs an account's requests one after another, so this would wait
    /// for a whole guide download, and retries a failure for 40 seconds.
    private static func ask(_ account: LiveTVAccount) async -> Int? {
        let id = account.id
        if limits[id] == nil { limits[id] = (try? await LiveTVStore.shared.status(for: id))?.maxConnections }
        lastAsked[id] = Date()
        guard let credentials = LiveTVAccountStore.shared.credentials(for: account) else { return nil }
        let client = XtreamClient(accountID: id, credentials: credentials, retry: .none)
        let info = try? await client.accountInfo().userInfo
        lastAsked[id] = Date()
        guard let info else { return nil }
        if let max = info.maxConnections { limits[id] = max }
        answers[id] = (info.activeConnections, Date())
        if let active = info.activeConnections {
            await LiveTVConnectionBudget.shared.providerCounts(active, accountID: id)
        }
        return info.activeConnections
    }

    /// The figure shown: the provider's count, never below this Apple TV's
    /// own (the provider can lag a few seconds behind a new stream).
    nonisolated static func inUse(_ entry: Entry) -> Int {
        max(entry.active ?? entry.here, entry.here)
    }
}

/// The corner panel: one line per provider, with a dot per connection
/// (filled: in use, faint: closed here but still counted) and "2 of 5 in use
/// · 1 here".
struct LiveConnectionsStatusView: View {
    var entries: [LiveConnectionsMonitor.Entry]
    var playingAccountID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(entries) { entry in
                line(entry, playing: entry.id == playingAccountID)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.72))
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }

    private func line(_ entry: LiveConnectionsMonitor.Entry, playing: Bool) -> some View {
        let inUse = LiveConnectionsMonitor.inUse(entry)
        let full = entry.max.map { inUse >= $0 } ?? false
        return HStack(spacing: 14) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(full ? LiveTVTokens.Color.warning : LiveTVTokens.Color.white(playing ? 0.9 : 0.55))
                .frame(width: 24)
            Text(entry.name)
                .font(.liveTV(18, playing ? .semibold : .medium))
                .foregroundStyle(LiveTVTokens.Color.white(playing ? 1 : 0.7))
                .lineLimit(1)
                .frame(maxWidth: 220, alignment: .leading)
            if let max = entry.max, max <= 10 {
                HStack(spacing: 5) {
                    ForEach(0..<max, id: \.self) { index in
                        Circle()
                            .fill(index < inUse - entry.clearing
                                  ? (full ? LiveTVTokens.Color.warning : LiveTVTokens.Color.success)
                                  : LiveTVTokens.Color.white(index < inUse ? 0.5 : 0.2))
                            .frame(width: 10, height: 10)
                    }
                }
            }
            Text(Self.summary(entry))
                .font(.liveTV(17).monospacedDigit())
                .foregroundStyle(LiveTVTokens.Color.white(0.66))
                .lineLimit(1)
        }
    }

    /// "2 of 5 in use · 1 here", with "· 3 clearing" for streams closed here
    /// that the provider still counts; "1 here" while there is no count.
    static func summary(_ entry: LiveConnectionsMonitor.Entry) -> String {
        let inUse = LiveConnectionsMonitor.inUse(entry) - entry.clearing
        let here = LiveTVText.string("livetv.connections.here", "\(entry.here) here")
        guard let max = entry.max, entry.active != nil else { return here }
        let text = LiveTVText.string("livetv.connections.inUse", "\(inUse) of \(max) in use") + " · " + here
        guard entry.clearing > 0 else { return text }
        return text + " · " + LiveTVText.string("livetv.connections.clearing", "\(entry.clearing) clearing")
    }
}
#endif
