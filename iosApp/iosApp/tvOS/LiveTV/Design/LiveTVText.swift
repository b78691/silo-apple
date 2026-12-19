#if os(tvOS)
import Foundation

/// Live TV's text, from its own string table (`LiveTV.xcstrings`, table
/// `LiveTV`), resolved in the app's language through Silo's `AppLanguage`.
/// Nothing here adds keys to Silo's `Localizable.xcstrings`.
enum LiveTVText {
    static let table = "LiveTV"

    static func resource(_ key: StaticString, _ value: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(key, defaultValue: value, table: table)
    }

    static func string(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        AppLanguage.string(resource(key, value))
    }

    // MARK: Guide

    static var tab: String { string("livetv.tab", "Live TV") }
    static var categories: String { string("livetv.guide.categories", "CATEGORIES") }
    static func groupCount(_ n: Int) -> String { string("livetv.guide.groupCount", "\(n) groups") }
    static func channelCount(_ n: Int) -> String { string("livetv.guide.channelCount", "\(n) channels") }
    static var favourites: String { string("livetv.guide.favourites", "Favourites") }
    static var allChannels: String { string("livetv.guide.allChannels", "All Channels") }
    static var recent: String { string("livetv.guide.recent", "Recent") }
    static var settings: String { string("livetv.guide.settings", "Live TV Settings") }
    static var jumpToNow: String { string("livetv.guide.jumpToNow", "Jump to Now") }
    static var today: String { string("livetv.guide.today", "Today") }
    static var tomorrow: String { string("livetv.guide.tomorrow", "Tomorrow") }
    static var yesterday: String { string("livetv.guide.yesterday", "Yesterday") }
    static var previousDay: String { string("livetv.guide.previousDay", "Previous day") }
    static var nextDay: String { string("livetv.guide.nextDay", "Next day") }
    static var live: String { string("livetv.status.live", "LIVE") }
    static var upNext: String { string("livetv.status.upNext", "UP NEXT") }
    static var catchUp: String { string("livetv.status.catchUp", "CATCH-UP") }
    static var watchLive: String { string("livetv.action.watchLive", "Watch Live") }
    static var startOver: String { string("livetv.action.startOver", "Start Over") }
    static var playFromStart: String { string("livetv.action.playFromStart", "Play from Start") }
    static var favouriteChannel: String { string("livetv.action.favourite", "Favourite channel") }
    static var more: String { string("livetv.action.more", "More") }
    static func started(_ time: String) -> String { string("livetv.guide.started", "Started \(time)") }
    static func left(_ duration: String) -> String { string("livetv.guide.left", "\(duration) left") }
    static func startsIn(_ duration: String) -> String { string("livetv.guide.startsIn", "Starts in \(duration)") }
    static func ended(_ time: String) -> String { string("livetv.guide.ended", "Ended \(time)") }
    static func nowOn(_ channel: String) -> String { string("livetv.guide.nowOn", "NOW ON \(channel)") }
    static func channelNumber(_ n: Int) -> String { string("livetv.guide.channelNumber", "CH \(n)") }
    static var noDescription: String { string("livetv.guide.noDescription", "No programme description available.") }
    static var noListings: String { string("livetv.guide.noListings", "No listings") }
    static func showCategories(_ channel: String) -> String {
        string("livetv.guide.showCategories", "\(channel): show categories")
    }
    static var catchUpBadge: String { string("livetv.badge.catchUp", "CATCH-UP") }
    static var liveBadge: String { string("livetv.badge.live", "LIVE") }
    static var newBadge: String { string("livetv.badge.new", "NEW") }
    static var emptyCategory: String { string("livetv.guide.emptyCategory", "No channels in this group.") }
    static var loading: String { string("livetv.guide.loading", "Loading channels…") }
    static var locked: String { string("livetv.guide.locked", "Locked") }
}
#endif
