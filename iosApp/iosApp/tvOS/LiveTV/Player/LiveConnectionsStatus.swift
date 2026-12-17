#if os(tvOS)
import Observation
import SwiftUI

/// Connections in use on each provider, for the player's top-left corner
/// while its controls are up: the provider's own count (`active_cons`, every
/// device on the login) against its limit, and how many are this Apple TV's.
///
/// Asks each provider only while the controls are up: once when they show
/// (unless it asked in the last `freshFor` seconds), then every
/// `providerInterval` while they stay. This Apple TV's own count is read
/// every `tick` (it costs nothing), and a change in it asks the provider
/// again soon, so a stream that just closed doesn't linger as "in use".
/// Hidden controls ask nothing.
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
    }

    /// This Apple TV's own count: read this often.
    static let tick: Duration = .seconds(1)
    /// The provider's count: asked this often while the controls stay up.
    static let providerInterval: TimeInterval = 5
    /// A count this recent is reused when the controls come up again.
    static let freshFor: TimeInterval = 4
    /// After this Apple TV's count changes, the provider is asked again this
    /// soon (it takes a moment to see a stream open or close).
    static let afterChange: TimeInterval = 2

    private(set) var entries: [Entry] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The provider counts last asked, shared by every player, so showing
    /// and hiding the controls doesn't ask again each time.
    private static var cache: [String: (active: Int?, max: Int?, at: Date)] = [:]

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

    /// One pass: every account's own count, and the provider's when it is
    /// due. Returns the own counts, to see changes on the next pass.
    private func refresh(playingAccountID: String, lastHere: [String: Int]) async -> [String: Int] {
        let accounts = LiveTVAccountStore.shared.accounts
        var next: [Entry] = []
        var hereNow: [String: Int] = [:]
        for account in accounts {
            let here = await LiveTVConnectionBudget.shared.activeCount(accountID: account.id)
            hereNow[account.id] = here
            let changed = lastHere[account.id].map { $0 != here } ?? false
            if changed, let cached = Self.cache[account.id] {
                // Ask again `afterChange` from now, not straight away.
                let due = Date().addingTimeInterval(Self.afterChange - Self.providerInterval)
                Self.cache[account.id] = (cached.active, cached.max, min(cached.at, due))
            }
            let counts = await Self.counts(for: account, maxAge: Self.providerInterval)
            next.append(Entry(id: account.id, name: account.name, active: counts.active, max: counts.max, here: here))
        }
        guard !Task.isCancelled else { return hereNow }
        if entries != Self.ordered(next, playing: playingAccountID) {
            entries = Self.ordered(next, playing: playingAccountID)
        }
        return hereNow
    }

    /// The playing account first, then the rest as in Settings.
    nonisolated static func ordered(_ entries: [Entry], playing: String) -> [Entry] {
        entries.filter { $0.id == playing } + entries.filter { $0.id != playing }
    }

    private static func counts(for account: LiveTVAccount, maxAge: TimeInterval = freshFor) async -> (active: Int?, max: Int?) {
        if let cached = cache[account.id], Date().timeIntervalSince(cached.at) < maxAge {
            return (cached.active, cached.max)
        }
        let stored = try? await LiveTVStore.shared.status(for: account.id)
        var result: (active: Int?, max: Int?) = (nil, stored?.maxConnections)
        if let credentials = LiveTVAccountStore.shared.credentials(for: account) {
            let client = await LiveTVClientRegistry.shared.client(accountID: account.id, credentials: credentials)
            if let info = try? await client.accountInfo() {
                result = (info.userInfo.activeConnections, info.userInfo.maxConnections ?? result.max)
            }
        }
        cache[account.id] = (result.active, result.max, Date())
        return result
    }

    /// The figure shown: the provider's count, never below this Apple TV's
    /// own (the provider can lag a few seconds behind a new stream).
    nonisolated static func inUse(_ entry: Entry) -> Int {
        max(entry.active ?? entry.here, entry.here)
    }
}

/// The corner panel: one line per provider, with a dot per connection
/// (filled: in use) and "2 of 5 in use · 1 here".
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
                            .fill(index < inUse ? (full ? LiveTVTokens.Color.warning : LiveTVTokens.Color.success)
                                  : LiveTVTokens.Color.white(0.2))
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

    /// "2 of 5 in use · 1 here", "1 here" when the provider gives no count.
    static func summary(_ entry: LiveConnectionsMonitor.Entry) -> String {
        let inUse = LiveConnectionsMonitor.inUse(entry)
        let here = LiveTVText.string("livetv.connections.here", "\(entry.here) here")
        guard let max = entry.max else { return here }
        return LiveTVText.string("livetv.connections.inUse", "\(inUse) of \(max) in use") + " · " + here
    }
}
#endif
