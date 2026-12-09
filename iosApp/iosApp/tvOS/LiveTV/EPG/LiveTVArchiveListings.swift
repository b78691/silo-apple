#if os(tvOS)
import Foundation

/// A channel's catch-up archive for the Catch-up browser: the listings the
/// guide already holds, and, when the archive reaches further back than the
/// guide keeps (two days by default) or the guide has no past of its own,
/// the provider's archive table for that one channel. At most one request
/// per channel per app run. The guide uses it too, when it scrolls back.
actor LiveTVArchiveListings {
    static let shared = LiveTVArchiveListings()

    /// The provider's answer per channel ("account#stream") for this run.
    private var fetched: [String: [LiveTVProgramme]] = [:]

    func listings(for channel: LiveTVChannel, now: Date, store: LiveTVStore, accounts: LiveTVAccountStore,
                  settings: LiveTVSettings) async -> [LiveTVProgramme] {
        let days = max(channel.archiveDays, 0)
        guard channel.hasArchive, days > 0 else { return [] }
        let oldest = now.addingTimeInterval(-TimeInterval(days) * 86_400)
        let local = (try? await store.programmes(accountID: channel.accountID, channelKeys: [channel.guideKey],
                                                 from: oldest, to: now))?[channel.guideKey] ?? []
        var all = local
        let guideReach = now.addingTimeInterval(-TimeInterval(settings.epgPastDays) * 86_400)
        // The archive reaches past what the guide keeps, or the guide's own
        // past is missing (a provider whose XMLTV starts today).
        let wanted = max(oldest, guideReach)
        let localReachesBack = local.map { $0.start }.min().map { $0 <= wanted.addingTimeInterval(3 * 3600) } ?? false
        if oldest < guideReach.addingTimeInterval(-3600) || !localReachesBack {
            all += await providerArchive(channel, store: store, accounts: accounts, settings: settings)
        }
        // The provider's rows count as guide rows here, so the two merge by
        // start (normalised keeps one per start) rather than one set winning.
        // Replayable only: started inside the archive window, and started.
        let replayable = all.filter { $0.start >= oldest && $0.start < now }
        return LiveTVProgramme.normalised(replayable)
    }

    private func providerArchive(_ channel: LiveTVChannel, store: LiveTVStore, accounts: LiveTVAccountStore,
                                 settings: LiveTVSettings) async -> [LiveTVProgramme] {
        let id = "\(channel.accountID)#\(channel.streamID)"
        if let known = fetched[id] { return known }
        guard let account = accounts.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = accounts.credentials(for: account)
        else { return [] }
        let client = await LiveTVClientRegistry.shared.client(accountID: account.id, credentials: credentials)
        let offset = TimeInterval(settings.epgTimeOffsetMinutes) * 60
        let listings = ((try? await client.simpleDataTable(streamID: channel.streamID))?.listings ?? []).map {
            LiveTVProgramme(channelKey: channel.guideKey, start: $0.start.addingTimeInterval(offset),
                            stop: $0.stop.addingTimeInterval(offset), title: $0.title,
                            description: $0.description)
        }
        fetched[id] = listings
        return listings
    }
}
#endif
