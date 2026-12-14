#if os(tvOS)
import Foundation

/// Text folded for matching: lower case, no accents, `&` as "and",
/// punctuation as spaces, single spaces.
enum SportsText {
    static func normalise(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "ß", with: "ss")
        var out = ""
        out.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Whether `needle` occurs in `haystack` as whole words (both normalised).
    static func contains(_ haystack: String, word needle: String) -> Bool {
        guard !needle.isEmpty else { return false }
        return " \(haystack) ".contains(" \(needle) ")
    }
}

/// The names a guide may use for a team.
enum SportsTeamNames {
    /// Club words that guides drop ("Arsenal FC" → "Arsenal").
    static let fillers: Set<String> = [
        "fc", "afc", "cf", "sc", "ac", "as", "ss", "ssc", "us", "fk", "sk", "sv", "bv", "vfl", "vfb", "tsg", "fsv",
        "rc", "rcd", "ud", "cd", "sd", "ca", "club", "de", "1", "04", "05", "1899", "1846", "1909",
    ]

    /// Names guides use that ESPN's don't contain, by ESPN's (normalised) name.
    static let aliases: [String: [String]] = [
        // Premier League
        "manchester united": ["man utd", "man united", "man u", "manchester utd"],
        "manchester city": ["man city"],
        "tottenham hotspur": ["tottenham", "spurs"],
        "wolverhampton wanderers": ["wolves", "wolverhampton"],
        "brighton and hove albion": ["brighton"],
        "newcastle united": ["newcastle"],
        "west ham united": ["west ham"],
        "nottingham forest": ["nottm forest", "nott m forest", "notts forest", "forest"],
        "leicester city": ["leicester"],
        "afc bournemouth": ["bournemouth"],
        "leeds united": ["leeds"],
        "sheffield united": ["sheff utd", "sheffield utd"],
        "ipswich town": ["ipswich"],
        "coventry city": ["coventry"],
        "crystal palace": ["palace"],
        "aston villa": ["villa"],
        // LaLiga
        "atletico madrid": ["atletico", "atleti", "atl madrid", "atletico de madrid"],
        "barcelona": ["barca", "fc barcelona"],
        "athletic club": ["athletic bilbao", "bilbao"],
        "real betis": ["betis"],
        "real sociedad": ["sociedad"],
        "celta vigo": ["celta", "celta de vigo"],
        "rayo vallecano": ["rayo"],
        "deportivo alaves": ["alaves"],
        "rcd mallorca": ["mallorca"],
        "rcd espanyol": ["espanyol"],
        // Serie A
        "internazionale": ["inter", "inter milan", "inter milano"],
        "ac milan": ["milan"],
        "juventus": ["juve"],
        "as roma": ["roma"],
        "lazio": ["ss lazio"],
        "napoli": ["ssc napoli"],
        "atalanta": ["atalanta bc"],
        "hellas verona": ["verona"],
        // Bundesliga
        "bayern munich": ["bayern", "bayern munchen", "bayern muenchen", "fc bayern"],
        "borussia dortmund": ["dortmund", "bvb"],
        "bayer leverkusen": ["leverkusen"],
        "borussia monchengladbach": ["gladbach", "monchengladbach", "m gladbach", "borussia m gladbach"],
        "rb leipzig": ["leipzig"],
        "eintracht frankfurt": ["frankfurt"],
        "vfb stuttgart": ["stuttgart"],
        "werder bremen": ["bremen"],
        "tsg hoffenheim": ["hoffenheim"],
        "1 fc union berlin": ["union berlin"],
        "1 fc koln": ["koln", "cologne", "fc cologne"],
        "vfl wolfsburg": ["wolfsburg"],
        "sc freiburg": ["freiburg"],
        "fsv mainz 05": ["mainz"],
        "fc augsburg": ["augsburg"],
        "st pauli": ["fc st pauli"],
        "hamburg sv": ["hamburg", "hsv"],
        // Ligue 1
        "paris saint germain": ["psg", "paris sg", "paris st germain"],
        "marseille": ["olympique marseille", "olympique de marseille"],
        "lyon": ["olympique lyonnais", "olympique lyon"],
        "as monaco": ["monaco"],
        "stade rennais": ["rennes"],
        "losc lille": ["lille"],
        "ogc nice": ["nice"],
        "rc lens": ["lens"],
        "stade brestois": ["brest"],
        "rc strasbourg": ["strasbourg"],
        // Eredivisie
        "psv eindhoven": ["psv"],
        "ajax amsterdam": ["ajax"],
        "feyenoord rotterdam": ["feyenoord"],
        "az alkmaar": ["az"],
        "fc twente": ["twente"],
        "fc utrecht": ["utrecht"],
        // NBA
        "philadelphia 76ers": ["sixers", "76ers"],
        "portland trail blazers": ["blazers", "trail blazers"],
        "cleveland cavaliers": ["cavs", "cavaliers"],
        "minnesota timberwolves": ["timberwolves", "t wolves"],
        "los angeles lakers": ["la lakers", "lakers"],
        "los angeles clippers": ["la clippers", "clippers"],
        "golden state warriors": ["warriors", "golden state"],
        "oklahoma city thunder": ["okc thunder", "thunder", "okc"],
        "new york knicks": ["knicks", "ny knicks"],
    ]

    /// Short names that are safe only because a guide uses them for this club.
    private static let shortAllowed: Set<String> = ["psv", "az", "psg", "bvb", "hsv", "okc", "inter", "roma", "lens", "nice", "juve"]

    static func variants(for team: SportsTeam, league: SportsLeague) -> [String] {
        var names: Set<String> = []
        let full = SportsText.normalise(team.name)
        names.insert(full)
        names.insert(SportsText.normalise(team.shortName))
        let stripped = full.split(separator: " ").filter { !fillers.contains(String($0)) }.joined(separator: " ")
        if !stripped.isEmpty { names.insert(stripped) }
        if league.nicknamesAreUnique {
            // "Grizzlies", "Leafs": the nickname alone is unique in its
            // league. The city alone is not ("Los Angeles").
            if let nickname = full.split(separator: " ").last { names.insert(String(nickname)) }
        } else if league == .collegeBasketball, let school = team.location {
            // "Michigan State": guides name the school, not the mascot.
            names.insert(SportsText.normalise(school))
        }
        for key in [full, stripped] {
            for alias in aliases[key] ?? [] { names.insert(SportsText.normalise(alias)) }
        }
        return names.filter { $0.count >= 4 || shortAllowed.contains($0) }.sorted { $0.count > $1.count }
    }
}

/// A channel showing a fixture, from the provider's guide.
struct SportsBroadcast: Hashable, Sendable {
    enum Strength: Int, Comparable, Sendable {
        /// One team and the competition named, starting at kick-off.
        case likely = 1
        /// Both teams named, on air at kick-off.
        case certain = 2
        static func < (a: Strength, b: Strength) -> Bool { a.rawValue < b.rawValue }
    }

    var channel: LiveTVChannel
    var programme: LiveTVProgramme
    var country: SportsCountry?
    var strength: Strength
}

/// Finds a fixture in guide listings: a listing on air at kick-off that
/// names both teams, or one team and the competition with a start close to
/// kick-off. Replays later in the day and previews days before are left out
/// by time.
struct SportsMatcher: Sendable {
    struct Prepared: Sendable {
        var fixture: SportsFixture
        var home: [String]
        var away: [String]
        var keywords: [String]
    }

    static func prepare(_ fixture: SportsFixture) -> Prepared {
        if let race = fixture.race {
            // "Formula 1: Monaco Grand Prix - Race": the place and the
            // session stand for the two teams.
            let place = race.grandPrix.hasSuffix(" GP") ? String(race.grandPrix.dropLast(3)) : race.grandPrix
            let names = [place + " grand prix", place + " gp", place].map(SportsText.normalise)
            return Prepared(fixture: fixture, home: names, away: race.guideWords, keywords: fixture.league.guideKeywords)
        }
        if let fight = fixture.fight {
            // "UFC 310: Pantoja vs Asakura": each fighter by surname or full
            // name; a numbered event's name ("UFC 310") counts for the red
            // corner, so "UFC 310 Main Card" at the start finds it too.
            func names(_ fighter: SportsTeam) -> [String] {
                [fighter.name, fighter.shortName].map(SportsText.normalise).filter { $0.count >= 4 }
            }
            let event = SportsText.normalise(fight.event)
            let numbered = event.contains(where: \.isNumber) ? [event] : []
            return Prepared(fixture: fixture, home: names(fixture.home) + numbered, away: names(fixture.away),
                            keywords: fixture.league.guideKeywords)
        }
        return Prepared(fixture: fixture,
                 home: SportsTeamNames.variants(for: fixture.home, league: fixture.league),
                 away: SportsTeamNames.variants(for: fixture.away, league: fixture.league),
                 keywords: fixture.league.guideKeywords)
    }

    /// A listing may start this long before kick-off (a build-up show that
    /// runs into the game) and still be the game.
    static let earliestStart: TimeInterval = 3 * 3600
    /// The weaker match must start this close to kick-off.
    static let looseWindow: TimeInterval = 20 * 60

    /// On air a few minutes into the game, and not a show that ended before
    /// it or a build-up that started hours earlier.
    static func isOnAir(_ programme: LiveTVProgramme, at kickoff: Date) -> Bool {
        programme.start <= kickoff.addingTimeInterval(15 * 60)
            && programme.stop > kickoff.addingTimeInterval(10 * 60)
            && programme.start >= kickoff.addingTimeInterval(-earliestStart)
    }

    static func strength(of programme: LiveTVProgramme, text: String, for prepared: Prepared) -> SportsBroadcast.Strength? {
        let kickoff = prepared.fixture.kickoff
        guard isOnAir(programme, at: kickoff) else { return nil }
        let hasHome = prepared.home.contains { SportsText.contains(text, word: $0) }
        let hasAway = prepared.away.contains { SportsText.contains(text, word: $0) }
        if hasHome && hasAway { return .certain }
        guard hasHome || hasAway, abs(programme.start.timeIntervalSince(kickoff)) <= looseWindow else { return nil }
        return prepared.keywords.contains { SportsText.contains(text, word: $0) } ? .likely : nil
    }

    /// The listing's searchable text: title, subtitle and the start of the
    /// description (where some guides put "Arsenal v Chelsea").
    static func text(of programme: LiveTVProgramme) -> String {
        var parts = [programme.title]
        if let subtitle = programme.subtitle { parts.append(subtitle) }
        if let description = programme.description { parts.append(String(description.prefix(240))) }
        return SportsText.normalise(parts.joined(separator: " "))
    }

    /// Every fixture's broadcasts among `listings` (channel key → listings).
    static func broadcasts(fixtures: [SportsFixture], channels: [LiveTVChannel],
                           listings: [String: [LiveTVProgramme]],
                           countryOf: (LiveTVChannel) -> SportsCountry?) -> [String: [SportsBroadcast]] {
        let prepared = fixtures.map(prepare)
        var result: [String: [SportsBroadcast]] = [:]
        let byKey = Dictionary(grouping: channels, by: \.guideKey)
        for (key, programmes) in listings {
            guard let keyChannels = byKey[key] else { continue }
            for programme in programmes {
                // Time first (cheap); the text only for a listing some
                // fixture could be.
                let candidates = prepared.filter { isOnAir(programme, at: $0.fixture.kickoff) }
                guard !candidates.isEmpty else { continue }
                let text = text(of: programme)
                for p in candidates {
                    guard let strength = strength(of: programme, text: text, for: p) else { continue }
                    for channel in keyChannels {
                        result[p.fixture.id, default: []].append(
                            SportsBroadcast(channel: channel, programme: programme, country: countryOf(channel),
                                            strength: strength))
                    }
                }
            }
        }
        // A channel once per fixture, at its strongest.
        return result.mapValues { list in
            var best: [String: SportsBroadcast] = [:]
            for b in list {
                let id = "\(b.channel.accountID)#\(b.channel.streamID)"
                if let old = best[id], old.strength >= b.strength { continue }
                best[id] = b
            }
            return Array(best.values)
        }
    }
}

/// Which country a channel is for, from how providers label them: a prefix
/// on the channel or its group ("UK: Sky Sports 1", "UK | SPORTS",
/// "[ES] DAZN 1"), a country's name in the group, or a broadcaster that only
/// exists in one country.
enum SportsCountryDetector {
    private static let codes: [String: SportsCountry] = [
        "uk": .uk, "gb": .uk, "en": .uk, "eng": .uk,
        "ie": .ie, "irl": .ie, "ir": .ie,
        "us": .us, "usa": .us,
        "ca": .ca, "can": .ca,
        "es": .es, "esp": .es, "sp": .es,
        "it": .it, "ita": .it,
        "de": .de, "ger": .de, "deu": .de, "at": .de, "ch": .de,
        "fr": .fr, "fra": .fr, "be": .fr,
        "nl": .nl, "ned": .nl, "hol": .nl,
        "pt": .pt, "por": .pt,
        "ar": .mena, "arb": .mena, "ara": .mena, "mena": .mena,
        "au": .au, "aus": .au,
    ]

    private static let names: [(String, SportsCountry)] = [
        ("united kingdom", .uk), ("england", .uk), ("british", .uk), ("ireland", .ie), ("irish", .ie),
        ("united states", .us), ("america", .us), ("canada", .ca), ("canadian", .ca),
        ("spain", .es), ("espana", .es), ("spanish", .es), ("italy", .it), ("italia", .it), ("italian", .it),
        ("germany", .de), ("deutschland", .de), ("german", .de), ("france", .fr), ("french", .fr),
        ("netherlands", .nl), ("nederland", .nl), ("dutch", .nl), ("holland", .nl), ("portugal", .pt),
        ("portuguese", .pt), ("arabic", .mena), ("arab", .mena), ("mena", .mena), ("australia", .au),
    ]

    /// Broadcasters found in only one of the countries.
    private static let brands: [(String, SportsCountry)] = [
        ("sky sports f1", .uk), ("sky sports", .uk), ("tnt sports", .uk), ("premier sports", .uk), ("bt sport", .uk),
        ("peacock", .us), ("nbc sports", .us), ("usa network", .us), ("nba tv", .us), ("nfl network", .us),
        ("nhl network", .us), ("nfl redzone", .us), ("redzone", .us), ("espn deportes", .us),
        ("fs1", .us), ("cbs sports", .us), ("tsn", .ca), ("sportsnet", .ca), ("movistar", .es), ("m laliga", .es),
        ("sky sport bundesliga", .de), ("sky sport calcio", .it), ("sky sport uno", .it), ("canal sport", .fr),
        ("ligue 1", .fr), ("ziggo sport", .nl), ("espn nl", .nl), ("sport tv", .pt), ("bein sports mena", .mena),
        ("optus sport", .au), ("stan sport", .au), ("kayo", .au),
    ]

    static func country(channelName: String, categoryName: String?) -> SportsCountry? {
        if let found = prefixCountry(channelName) { return found }
        if let categoryName {
            if let found = prefixCountry(categoryName) { return found }
            let category = SportsText.normalise(categoryName)
            if let found = names.first(where: { SportsText.contains(category, word: $0.0) })?.1 { return found }
        }
        let name = SportsText.normalise(channelName)
        if let found = names.first(where: { SportsText.contains(name, word: $0.0) })?.1 { return found }
        return brands.first(where: { SportsText.contains(name, word: $0.0) })?.1
    }

    /// "UK: …", "UK | …", "[UK] …", "|UK| …", "UK - …", "UK ▎…".
    static func prefixCountry(_ text: String) -> SportsCountry? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " |[](){}▎┃#*").union(.whitespaces))
        var letters = ""
        for ch in trimmed {
            if ch.isLetter, ch.isASCII { letters.append(ch) } else { break }
            if letters.count > 4 { return nil }
        }
        guard letters.count >= 2 else { return nil }
        let rest = trimmed.dropFirst(letters.count)
        // The code must stand alone: followed by a separator, not more of a word.
        guard let next = rest.first, !next.isLetter else { return nil }
        guard next == ":" || next == "|" || next == "-" || next == "]" || next == ")" || next == " " || next == "▎" || next == "┃"
        else { return nil }
        // "UK " needs a separator or upper-case code, so "Sky Sports" isn't read as "SK".
        if next == " ", letters != letters.uppercased() { return nil }
        return codes[letters.lowercased()]
    }
}

/// One channel as the viewer thinks of it: the provider's copies of it
/// ("Sky Sports Main Event FHD", "… HD", "… SD") folded into one row with
/// a badge per copy; the best copy plays.
struct SportsChannelGroup: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var country: SportsCountry?
    var broadcasts: [SportsBroadcast]
    var badges: [String]

    var primary: SportsBroadcast { broadcasts[0] }

    private static let qualityWords: Set<String> = [
        "uhd", "fhd", "hd", "sd", "4k", "hevc", "h265", "1080p", "1080", "720p", "720", "50fps", "60fps", "raw",
        "backup", "vip", "plus", "hdr", "8k", "multi", "audio", "eng", "en",
    ]

    private static func rank(_ badge: String?) -> Int {
        switch badge {
        case "4K": return 0
        case "HD": return 1
        case nil: return 2
        default: return 3
        }
    }

    static func make(_ broadcasts: [SportsBroadcast]) -> [SportsChannelGroup] {
        var groups: [String: [SportsBroadcast]] = [:]
        var order: [String] = []
        for b in broadcasts {
            let display = LiveTVChannelStyle.displayName(b.channel.name)
            let words = SportsText.normalise(display).split(separator: " ").map(String.init)
                .filter { !qualityWords.contains($0) }
            let key = "\(b.country?.rawValue ?? "-")|\(b.channel.accountID)|\(words.joined(separator: " "))"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(b)
        }
        return order.map { key in
            let list = groups[key]!.sorted { a, b in
                if a.strength != b.strength { return a.strength > b.strength }
                let ra = rank(LiveTVChannelStyle.qualityBadge(a.channel.name))
                let rb = rank(LiveTVChannelStyle.qualityBadge(b.channel.name))
                if ra != rb { return ra < rb }
                return a.channel.number < b.channel.number
            }
            let badges = list.compactMap { LiveTVChannelStyle.qualityBadge($0.channel.name) }
            var seen = Set<String>()
            let first = list[0]
            return SportsChannelGroup(
                id: key, name: Self.cleanName(LiveTVChannelStyle.displayName(first.channel.name)),
                country: first.country, broadcasts: list, badges: badges.filter { seen.insert($0).inserted }
            )
        }
    }

    /// The display name without trailing quality words.
    static func cleanName(_ name: String) -> String {
        var words = name.split(separator: " ").map(String.init)
        while let last = words.last, qualityWords.contains(SportsText.normalise(last)) { words.removeLast() }
        return words.isEmpty ? name : words.joined(separator: " ")
    }

    /// Groups for one fixture: the viewer's country first, then the other
    /// countries by how many channels they have, unknown last.
    static func ordered(_ groups: [SportsChannelGroup], first country: SportsCountry?) -> [(SportsCountry?, [SportsChannelGroup])] {
        let byCountry = Dictionary(grouping: groups, by: \.country)
        let sortedGroups: ([SportsChannelGroup]) -> [SportsChannelGroup] = { list in
            list.sorted { a, b in
                if a.primary.strength != b.primary.strength { return a.primary.strength > b.primary.strength }
                if a.broadcasts.count != b.broadcasts.count { return a.broadcasts.count > b.broadcasts.count }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        var keys = Array(byCountry.keys)
        keys.sort { a, b in
            if a == country { return true }
            if b == country { return false }
            if a == nil { return false }
            if b == nil { return true }
            let ca = byCountry[a]?.count ?? 0, cb = byCountry[b]?.count ?? 0
            if ca != cb { return ca > cb }
            return (a?.name ?? "") < (b?.name ?? "")
        }
        return keys.map { ($0, sortedGroups(byCountry[$0] ?? [])) }
    }
}
#endif
