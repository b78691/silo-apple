#if os(tvOS)
import Foundation

/// The channels, programmes and times from `LiveTV-Design/source/Main.dc.html`,
/// so demo-mode screenshots line up with the designs. Debug builds only use
/// it (`-LiveTVDemo`); it never touches the network or the real cache.
final class LiveTVDemoSource: LiveTVGuideSource, @unchecked Sendable {
    let accountID = "demo"

    /// Tue 8 Dec 2026, 07:13 in the device's time zone.
    static let now: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 8; c.hour = 7; c.minute = 13
        return Calendar.current.date(from: c)!
    }()

    /// 07:00, minute 0 of the design's timeline.
    static let base: Date = now.addingTimeInterval(-13 * 60)

    private struct Show {
        var title: String; var start: Int; var minutes: Int; var description: String?
        var flags: LiveTVProgrammeFlags = []
    }
    private struct Channel {
        var number: Int; var name: String; var mono: String; var tint: String; var group: String
        var favourite: Bool; var archive: Bool; var shows: [Show]
    }

    private static let channels: [Channel] = [
        Channel(number: 101, name: "BBC One HD", mono: "ONE", tint: "#2a5b8c", group: "ent", favourite: true, archive: true, shows: [
            Show(title: "Breakfast", start: -60, minutes: 195, description: "The latest news, sport, business and weather, live from the Breakfast studio in Salford.", flags: .live),
            Show(title: "Morning Live", start: 135, minutes: 45, description: "Practical advice and expert tips to help viewers make the most of everyday life."),
        ]),
        Channel(number: 102, name: "ITV1 HD", mono: "ITV", tint: "#2f6b52", group: "ent", favourite: false, archive: true, shows: [
            Show(title: "Good Morning Britain", start: -60, minutes: 210, description: "Breaking news, entertainment and topical debate to start the day, with the latest weather and travel."),
            Show(title: "Lorraine", start: 150, minutes: 60, description: "Showbiz, fashion and the day's talking points."),
        ]),
        Channel(number: 103, name: "Channel 4 HD", mono: "4", tint: "#5a3d7a", group: "ent", favourite: false, archive: true, shows: [
            Show(title: "The Simpsons", start: -30, minutes: 40, description: "Homer takes a job at a rival power plant."),
            Show(title: "Frasier", start: 10, minutes: 30, description: "Frasier tries far too hard to impress his new neighbour."),
            Show(title: "The Big Bang Theory", start: 40, minutes: 30, description: "Sheldon refuses to leave the apartment."),
            Show(title: "Young Sheldon", start: 70, minutes: 30, description: "Sheldon enters a statewide science fair.", flags: .new),
            Show(title: "Undercover Boss", start: 100, minutes: 60, description: "A chief executive goes undercover in their own company."),
            Show(title: "Location, Location, Location", start: 160, minutes: 60, description: "House hunting in the Cotswolds."),
        ]),
        Channel(number: 104, name: "Sky News HD", mono: "SKY", tint: "#7a2e35", group: "news", favourite: true, archive: false, shows: [
            Show(title: "Sky News Breakfast", start: -60, minutes: 240, description: "The day's top stories, live, with business, sport and a look at the papers."),
        ]),
        Channel(number: 105, name: "Sky Sports HD", mono: "SS", tint: "#1f4f7a", group: "sport", favourite: false, archive: true, shows: [
            Show(title: "Sports News", start: 0, minutes: 30, description: "The latest headlines from around the sporting world."),
            Show(title: "Premier League Daily", start: 30, minutes: 60, description: "Reaction, interviews and analysis from the weekend's fixtures."),
            Show(title: "Live: World Darts Championship", start: 90, minutes: 150, description: "Afternoon session from Alexandra Palace."),
        ]),
        Channel(number: 106, name: "Film4 HD", mono: "F4", tint: "#6b4a2a", group: "movie", favourite: false, archive: false, shows: [
            Show(title: "Paddington 2", start: -25, minutes: 110, description: "Paddington takes on odd jobs to buy the perfect present for Aunt Lucy's birthday."),
            Show(title: "Jurassic Park", start: 85, minutes: 135, description: "A theme park of cloned dinosaurs goes catastrophically wrong."),
        ]),
        Channel(number: 107, name: "Dave HD", mono: "DAVE", tint: "#2d6a6a", group: "ent", favourite: true, archive: true, shows: [
            Show(title: "Top Gear", start: -30, minutes: 60, description: "The team test supercars across the Scottish Highlands."),
            Show(title: "Taskmaster", start: 30, minutes: 60, description: "Five comedians attempt a series of absurd tasks."),
            Show(title: "Would I Lie to You?", start: 90, minutes: 30, description: "Comedy panel show of truths and lies."),
            Show(title: "QI XL", start: 120, minutes: 60, description: "An extended edition of the quiz of interesting facts."),
        ]),
        Channel(number: 108, name: "CBBC HD", mono: "CBBC", tint: "#4f7a2a", group: "kids", favourite: false, archive: true, shows: [
            Show(title: "Blue Peter", start: 0, minutes: 30), Show(title: "Odd Squad", start: 30, minutes: 25),
            Show(title: "Horrible Histories", start: 55, minutes: 30), Show(title: "Newsround", start: 85, minutes: 10),
            Show(title: "Danger Mouse", start: 95, minutes: 25), Show(title: "Operation Ouch!", start: 120, minutes: 30),
            Show(title: "The Dumping Ground", start: 150, minutes: 30),
        ]),
        Channel(number: 109, name: "BBC News HD", mono: "NEWS", tint: "#8a2a2a", group: "news", favourite: false, archive: true, shows: [
            Show(title: "BBC News", start: 0, minutes: 60, description: "The latest national and international news."),
            Show(title: "BBC News", start: 60, minutes: 60, description: "The latest national and international news."),
            Show(title: "BBC News", start: 120, minutes: 60, description: "The latest national and international news."),
        ]),
    ]

    private struct Group { var id: String; var name: String; var count: Int; var locked: Bool; var numbers: [Int]? ; var group: String? }

    private static let groups: [Group] = [
        Group(id: "uk-ent", name: "UK | Entertainment", count: 64, locked: false, numbers: nil, group: "ent"),
        Group(id: "uk-news", name: "UK | News", count: 18, locked: false, numbers: nil, group: "news"),
        Group(id: "uk-sky", name: "UK | Sky Sports", count: 22, locked: false, numbers: nil, group: "sport"),
        Group(id: "uk-mov", name: "UK | Movies", count: 31, locked: false, numbers: nil, group: "movie"),
        Group(id: "uk-kids", name: "UK | Kids", count: 15, locked: false, numbers: nil, group: "kids"),
        Group(id: "uk-doc", name: "UK | Documentaries", count: 20, locked: false, numbers: [103, 107], group: nil),
        Group(id: "us-ent", name: "US | Entertainment", count: 48, locked: false, numbers: [103, 106, 107], group: nil),
        Group(id: "ppv", name: "Sports | PPV Events", count: 9, locked: false, numbers: nil, group: "sport"),
        Group(id: "adult", name: "Adult", count: 0, locked: true, numbers: [], group: nil),
    ]

    private var favourites: Set<Int>

    init() {
        favourites = Set(Self.channels.filter(\.favourite).map(\.number))
        for c in Self.channels {
            LiveTVChannelStyle.overrides[c.number] = c.tint
            LiveTVChannelStyle.monoOverrides[c.number] = c.mono
        }
    }

    private static func model(_ c: Channel) -> LiveTVChannel {
        LiveTVChannel(accountID: "demo", streamID: c.number, number: c.number, name: c.name, iconURL: nil,
                      epgChannelID: "demo.\(c.number)", categoryID: c.group, hasArchive: c.archive,
                      archiveDays: c.archive ? 7 : 0, isAdult: false)
    }

    func categories() async -> [LiveTVGuideCategory] {
        [
            LiveTVGuideCategory(kind: .favourites, name: LiveTVText.favourites, count: 12, isLocked: false),
            LiveTVGuideCategory(kind: .all, name: LiveTVText.allChannels, count: 412, isLocked: false),
        ] + Self.groups.map {
            LiveTVGuideCategory(kind: .provider($0.id), name: $0.name, count: $0.count, isLocked: $0.locked)
        }
    }

    func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] {
        let list: [Channel]
        switch category.kind {
        case .favourites: list = Self.channels.filter { favourites.contains($0.number) }
        case .all: list = Self.channels
        case .recent, .custom: list = []
        case .provider(let id):
            guard let group = Self.groups.first(where: { $0.id == id }), !group.locked else { return [] }
            if let numbers = group.numbers { list = Self.channels.filter { numbers.contains($0.number) } }
            else { list = Self.channels.filter { $0.group == group.group } }
        }
        return list.map(Self.model)
    }

    func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] {
        var result: [String: [LiveTVProgramme]] = [:]
        for channel in channels {
            guard let c = Self.channels.first(where: { $0.number == channel.streamID }) else { continue }
            result[channel.guideKey] = c.shows.map { show in
                let start = Self.base.addingTimeInterval(TimeInterval(show.start * 60))
                return LiveTVProgramme(channelKey: channel.guideKey, start: start,
                                       stop: start.addingTimeInterval(TimeInterval(show.minutes * 60)),
                                       title: show.title, description: show.description, flags: show.flags)
            }
            .filter { $0.stop > from && $0.start < to }
        }
        return result
    }

    /// Guide search on the design's channels and programmes.
    func searchChannels(_ text: String, limit: Int) async -> [LiveTVChannel] {
        Self.channels.filter { $0.name.localizedCaseInsensitiveContains(text) }.prefix(limit).map(Self.model)
    }

    func searchProgrammes(_ text: String, now: Date, limit: Int) async -> [(LiveTVChannel, LiveTVProgramme)] {
        var out: [(LiveTVChannel, LiveTVProgramme)] = []
        for c in Self.channels {
            let channel = Self.model(c)
            for show in c.shows where show.title.localizedCaseInsensitiveContains(text) {
                let start = Self.base.addingTimeInterval(TimeInterval(show.start * 60))
                out.append((channel, LiveTVProgramme(channelKey: channel.guideKey, start: start,
                                                     stop: start.addingTimeInterval(TimeInterval(show.minutes * 60)),
                                                     title: show.title, description: show.description, flags: show.flags)))
            }
        }
        return Array(out.prefix(limit))
    }

    func isFavourite(_ channel: LiveTVChannel) -> Bool { favourites.contains(channel.streamID) }

    func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {
        if value { favourites.insert(channel.streamID) } else { favourites.remove(channel.streamID) }
    }

    func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?) {
        ("1080P", "AAC STEREO")
    }
}
#endif
