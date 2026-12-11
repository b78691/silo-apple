#if os(tvOS)
import Foundation
import Observation
import os

/// Match details, league tables and team schedules, asked for only when a
/// screen that shows them is open, and kept so that opening it again costs
/// nothing:
///
/// - A game's details: once when its page opens a tab that needs them,
///   then once a minute while it is live and that tab is on screen. A
///   finished game's are kept on disk for good; before kick-off they're
///   kept until it starts (at most six hours).
/// - A league table: six hours, or until a game in that league finishes.
/// - A team's schedule: a day, or until one of its games finishes.
///
/// Every request goes through ESPN's shared budget (`SportsRequestGate`);
/// a key that just failed isn't asked again for two minutes. While ESPN
/// is unavailable a football table comes from TheSportsDB instead (its
/// top five with the free key), and is replaced as soon as ESPN answers.
@MainActor
@Observable
final class SportsInsights {
    static let shared = SportsInsights()

    struct Entry<Value: Codable & Sendable>: Codable, Sendable {
        var value: Value
        var fetchedAt: Date
        /// From TheSportsDB, while ESPN was unavailable.
        var fromFallback = false
        /// The finished games known when it was fetched: one finishing
        /// since makes a table or schedule out of date.
        var settledIDs: Set<String> = []
        /// The game's state when its details were fetched.
        var state: SportsFixture.State?
    }

    private(set) var details: [String: Entry<SportsMatchDetails>] = [:]
    private(set) var tables: [SportsLeague: Entry<SportsTable>] = [:]
    private(set) var schedules: [String: Entry<SportsTeamSchedule>] = [:]
    /// Keys being fetched ("d:…", "t:…", "s:…").
    private(set) var loading: Set<String> = []
    /// Keys whose last request failed (their screen says so).
    private(set) var failed: Set<String> = []

    @ObservationIgnored private let center: SportsCenter
    @ObservationIgnored private let client: SportsInsightClient
    @ObservationIgnored private let settings: LiveTVSettings
    @ObservationIgnored private let disk: SportsInsightDisk
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var failedAt: [String: Date] = [:]
    @ObservationIgnored private var diskChecked: Set<String> = []
    /// What was read back from disk, kept apart from the observed stores so
    /// a screen reading them while it draws changes nothing it observes.
    @ObservationIgnored private var diskDetails: [String: Entry<SportsMatchDetails>] = [:]
    @ObservationIgnored private var diskTables: [SportsLeague: Entry<SportsTable>] = [:]
    @ObservationIgnored private var diskSchedules: [String: Entry<SportsTeamSchedule>] = [:]
    @ObservationIgnored private var isDemo = false

    /// Seconds before a failed key is asked again.
    static let retryAfterFailure: TimeInterval = 120

    init(center: SportsCenter = .shared, client: SportsInsightClient = SportsInsightClient(),
         settings: LiveTVSettings = .shared, disk: SportsInsightDisk = SportsInsightDisk(),
         clock: @escaping () -> Date = { Date() }) {
        self.center = center
        self.client = client
        self.settings = settings
        self.disk = disk
        self.clock = clock
    }

    // MARK: Reading

    func matchDetails(_ fixtureID: String) -> SportsMatchDetails? { detailsEntry(fixtureID)?.value }

    func table(_ league: SportsLeague) -> SportsTable? { tableEntry(league)?.value }

    func schedule(_ team: SportsFavourite) -> SportsTeamSchedule? { scheduleEntry(team)?.value }

    func isLoading(_ key: String) -> Bool { loading.contains(key) }

    func hasFailed(_ key: String) -> Bool { failed.contains(key) }

    static func detailsKey(_ fixtureID: String) -> String { "d:\(fixtureID)" }
    static func tableKey(_ league: SportsLeague) -> String { "t:\(league.rawValue)" }
    static func scheduleKey(_ team: SportsFavourite) -> String { "s:\(team.id)" }

    private func detailsEntry(_ fixtureID: String) -> Entry<SportsMatchDetails>? {
        if let entry = details[fixtureID] ?? diskDetails[fixtureID] { return entry }
        let name = "details-\(SportsInsightDisk.safe(fixtureID))"
        guard !diskChecked.contains(name) else { return nil }
        diskChecked.insert(name)
        let entry = disk.load(Entry<SportsMatchDetails>.self, name: name)
        diskDetails[fixtureID] = entry
        return entry
    }

    private func tableEntry(_ league: SportsLeague) -> Entry<SportsTable>? {
        if let entry = tables[league] ?? diskTables[league] { return entry }
        let name = "table-\(league.rawValue)"
        guard !diskChecked.contains(name) else { return nil }
        diskChecked.insert(name)
        let entry = disk.load(Entry<SportsTable>.self, name: name)
        diskTables[league] = entry
        return entry
    }

    private func scheduleEntry(_ team: SportsFavourite) -> Entry<SportsTeamSchedule>? {
        if let entry = schedules[team.id] ?? diskSchedules[team.id] { return entry }
        let name = "schedule-\(SportsInsightDisk.safe(team.id))"
        guard !diskChecked.contains(name) else { return nil }
        diskChecked.insert(name)
        let entry = disk.load(Entry<SportsTeamSchedule>.self, name: name)
        diskSchedules[team.id] = entry
        return entry
    }

    // MARK: Freshness

    /// Whether a game's details should be asked for again.
    nonisolated static func detailsNeedRefresh(fetchedAt: Date, stateAtFetch: SportsFixture.State?,
                                               fixture: SportsFixture, now: Date) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        if age < 45 { return false }
        switch fixture.state {
        case .finished: return stateAtFetch != .finished
        case .live: return true
        case .postponed: return age > 24 * 3600
        case .scheduled: return now >= fixture.kickoff ? age > 60 : age > 6 * 3600
        }
    }

    /// Whether a table or schedule should be asked for again.
    nonisolated static func needsRefresh(fetchedAt: Date, fromFallback: Bool, settledAtFetch: Set<String>,
                                         settledNow: Set<String>, maxAge: TimeInterval, now: Date) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        if age < 60 { return false }
        if fromFallback { return age > 30 * 60 }
        if !settledNow.isSubset(of: settledAtFetch) { return true }
        return age > maxAge
    }

    /// Whether `key` may be asked for now: not already on its way, and not
    /// failed within the last two minutes (unless the viewer asked).
    private func begin(_ key: String, force: Bool) -> Bool {
        guard !loading.contains(key) else { return false }
        if !force, let at = failedAt[key], clock().timeIntervalSince(at) < Self.retryAfterFailure { return false }
        loading.insert(key)
        return true
    }

    private func finish(_ key: String, ok: Bool) {
        loading.remove(key)
        if ok {
            failed.remove(key)
            failedAt[key] = nil
        } else {
            failed.insert(key)
            failedAt[key] = clock()
        }
    }

    // MARK: Loading

    /// A game's Match Centre and Form & H2H.
    func loadDetails(for fixture: SportsFixture, force: Bool = false) async {
        guard !isDemo, fixture.race == nil, !fixture.id.contains(":sdb-") else { return }
        if let entry = detailsEntry(fixture.id), !force,
           !Self.detailsNeedRefresh(fetchedAt: entry.fetchedAt, stateAtFetch: entry.state, fixture: fixture, now: clock()) {
            return
        }
        let key = Self.detailsKey(fixture.id)
        guard begin(key, force: force) else { return }
        do {
            let value = try await client.details(for: fixture)
            let entry = Entry(value: value, fetchedAt: clock(), state: fixture.state)
            details[fixture.id] = entry
            if fixture.state == .finished { disk.save(entry, name: "details-\(SportsInsightDisk.safe(fixture.id))") }
            finish(key, ok: true)
        } catch {
            finish(key, ok: false)
        }
    }

    /// A league's table (college basketball: the AP Top 25).
    func loadTable(_ league: SportsLeague, force: Bool = false) async {
        guard !isDemo else { return }
        let settled = center.finishedIDs { $0.league == league }
        let existing = tableEntry(league)
        if let existing, !force,
           !Self.needsRefresh(fetchedAt: existing.fetchedAt, fromFallback: existing.fromFallback,
                              settledAtFetch: existing.settledIDs, settledNow: settled, maxAge: 6 * 3600, now: clock()) {
            return
        }
        let key = Self.tableKey(league)
        guard begin(key, force: force) else { return }
        var entry: Entry<SportsTable>?
        if let table = try? await client.table(league) {
            entry = Entry(value: table, fetchedAt: clock(), settledIDs: settled)
        } else if existing == nil || existing?.fromFallback == true,
                  let table = try? await SportsDBClient(key: settings.sportsDBKey).table(league) {
            // Only with nothing better to show: a stale full table beats a
            // fresh top five.
            entry = Entry(value: table, fetchedAt: clock(), fromFallback: true, settledIDs: settled)
        }
        guard let entry else {
            finish(key, ok: false)
            return
        }
        tables[league] = entry
        disk.save(entry, name: "table-\(league.rawValue)")
        finish(key, ok: true)
    }

    /// A team's games to come and its latest results.
    func loadSchedule(_ team: SportsFavourite, force: Bool = false) async {
        guard !isDemo, !team.team.id.hasPrefix("sdb:"), !team.team.id.hasPrefix("driver:"), !team.league.isMotorsport else { return }
        let settled = center.finishedIDs { team.plays(in: $0) }
        if let existing = scheduleEntry(team), !force,
           !Self.needsRefresh(fetchedAt: existing.fetchedAt, fromFallback: false, settledAtFetch: existing.settledIDs,
                              settledNow: settled, maxAge: 24 * 3600, now: clock()) {
            return
        }
        let key = Self.scheduleKey(team)
        guard begin(key, force: force) else { return }
        do {
            let value = try await client.schedule(teamID: team.team.id, league: team.league, now: clock())
            let entry = Entry(value: value, fetchedAt: clock(), settledIDs: settled)
            schedules[team.id] = entry
            disk.save(entry, name: "schedule-\(SportsInsightDisk.safe(team.id))")
            finish(key, ok: true)
        } catch {
            finish(key, ok: false)
        }
    }

    #if DEBUG
    /// Demo mode (screenshots): fixed details, tables and schedules.
    func installDemo(details: [String: SportsMatchDetails], tables: [SportsTable], schedules: [String: SportsTeamSchedule]) {
        isDemo = true
        let now = clock()
        self.details = details.mapValues { Entry(value: $0, fetchedAt: now) }
        self.tables = Dictionary(tables.map { ($0.league, Entry(value: $0, fetchedAt: now)) }, uniquingKeysWith: { a, _ in a })
        self.schedules = schedules.mapValues { Entry(value: $0, fetchedAt: now) }
    }
    #endif
}

/// Insights kept between launches: `Caches/LiveTV/SportsInsights/*.json`.
/// Files untouched for 14 days are removed on the first save of a launch.
final class SportsInsightDisk: @unchecked Sendable {
    private let directory: URL
    private var pruned = false
    private let lock = NSLock()
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Sports")

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LiveTV", isDirectory: true).appendingPathComponent("SportsInsights", isDirectory: true)
    }

    /// A file name from an id ("premierLeague:401878746").
    static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("\(name).json")) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func save<T: Encodable & Sendable>(_ value: T, name: String) {
        let directory = directory
        let shouldPrune: Bool = lock.withLock {
            defer { pruned = true }
            return !pruned
        }
        Task.detached(priority: .utility) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONEncoder().encode(value).write(to: directory.appendingPathComponent("\(name).json"), options: .atomic)
            } catch {
                Self.logger.info("Sports insight not written: \(String(describing: error), privacy: .public)")
            }
            guard shouldPrune,
                  let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
            else { return }
            let cutoff = Date().addingTimeInterval(-14 * 86_400)
            for url in files {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if modified < cutoff { try? FileManager.default.removeItem(at: url) }
            }
        }
    }
}
#endif
