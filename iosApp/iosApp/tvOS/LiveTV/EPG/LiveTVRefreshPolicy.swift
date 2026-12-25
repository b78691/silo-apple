#if os(tvOS)
import Foundation

/// When an account may talk to its provider. Pure, so the rules are tested
/// directly.
struct LiveTVRefreshPolicy: Equatable, Sendable {
    var channelInterval: TimeInterval
    var epgInterval: TimeInterval
    /// Refresh Now works at most this often per account.
    var manualCooldown: TimeInterval = 5 * 60
    /// The guide is refreshed early when it runs out within this window…
    var epgLookahead: TimeInterval = 24 * 3600
    /// …but never more often than this, whatever the guide covers.
    var minimumInterval: TimeInterval = TimeInterval(LiveTVSettings.minimumRefreshHours) * 3600

    /// Off: a channel list is fetched only when the account has none yet
    /// (and by Refresh Now), never again on a schedule.
    var autoUpdateChannels: Bool

    init(channelHours: Int, epgHours: Int, autoUpdateChannels: Bool = true) {
        channelInterval = TimeInterval(max(channelHours, LiveTVSettings.minimumRefreshHours)) * 3600
        epgInterval = TimeInterval(max(epgHours, LiveTVSettings.minimumRefreshHours)) * 3600
        self.autoUpdateChannels = autoUpdateChannels
    }

    init(settings: LiveTVSettings) {
        self.init(channelHours: settings.channelRefreshHours, epgHours: settings.epgRefreshHours,
                  autoUpdateChannels: settings.autoUpdateChannels)
    }

    /// When the channel list is next due on the schedule: nil when automatic
    /// updates are off, or nothing has been fetched yet (that sync is due
    /// at once, by `needsChannelSync`).
    func nextChannelSync(_ status: LiveTVAccountStatus) -> Date? {
        guard autoUpdateChannels, let last = status.lastChannelSync else { return nil }
        return last.addingTimeInterval(channelInterval)
    }

    func isBackingOff(_ status: LiveTVAccountStatus, now: Date) -> Date? {
        guard let until = status.backoffUntil, until > now else { return nil }
        return until
    }

    func needsChannelSync(_ status: LiveTVAccountStatus, hasChannels: Bool, now: Date) -> Bool {
        guard hasChannels, let last = status.lastChannelSync, last <= now else { return true }
        guard autoUpdateChannels else { return false }
        return now.timeIntervalSince(last) >= channelInterval
    }

    func needsGuideSync(_ status: LiveTVAccountStatus, hasGuide: Bool, now: Date) -> Bool {
        guard hasGuide, let last = status.lastEPGSync, last <= now else { return true }
        let age = now.timeIntervalSince(last)
        if age >= epgInterval { return true }
        if age >= minimumInterval, let end = status.epgCoversUntil, end < now.addingTimeInterval(epgLookahead) {
            return true
        }
        return false
    }

    /// When Refresh Now may run again, or nil if it may run now.
    func manualRefreshAvailable(_ status: LiveTVAccountStatus, now: Date) -> Date? {
        guard let last = status.lastManualRefresh, last <= now else { return nil }
        let next = last.addingTimeInterval(manualCooldown)
        return next > now ? next : nil
    }

    /// How long an account with no channels yet stays quiet after a failure.
    /// An empty guide is worth another try much sooner than a cached one.
    var emptyAccountBackoff: TimeInterval = 15 * 60

    /// After a failed sync, how long the account stays quiet: the rest of
    /// its refresh interval, or `emptyAccountBackoff` while it has no
    /// channels to show.
    func backoffAfterFailure(now: Date, hasChannels: Bool = true) -> Date {
        now.addingTimeInterval(hasChannels ? min(channelInterval, epgInterval) : emptyAccountBackoff)
    }

    /// Per-channel fallback listings are reused for the guide interval.
    var fallbackLifetime: TimeInterval { epgInterval }
}
#endif
