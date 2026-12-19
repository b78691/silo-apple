#if os(tvOS)
import Foundation
import os

// MARK: - Cached models

struct LiveTVCategory: Equatable, Hashable, Sendable, Identifiable {
    var accountID: String
    var id: String
    var name: String
    var sortIndex: Int
    var channelCount: Int
}

struct LiveTVChannel: Equatable, Hashable, Sendable, Identifiable {
    var accountID: String
    var streamID: Int
    var number: Int
    var name: String
    var iconURL: String?
    var epgChannelID: String?
    var categoryID: String?
    var hasArchive: Bool
    var archiveDays: Int
    var isAdult: Bool

    var id: Int { streamID }

    /// The key its listings are stored under: the XMLTV channel id when the
    /// provider gave one, otherwise the stream (listings then come only from
    /// the per-channel fallback).
    var guideKey: String { Self.guideKey(epgChannelID: epgChannelID, streamID: streamID) }

    static func guideKey(epgChannelID: String?, streamID: Int) -> String {
        if let epg = epgChannelID?.trimmingCharacters(in: .whitespaces).lowercased(), !epg.isEmpty { return epg }
        return "stream:\(streamID)"
    }
}

struct LiveTVProgramme: Equatable, Hashable, Sendable {
    enum Source: Int, Sendable { case xmltv = 0, shortEPG = 1 }

    var channelKey: String
    var start: Date
    var stop: Date
    var title: String
    var subtitle: String?
    var description: String?
    var source: Source = .xmltv
    /// The guide's first `<category>`, mapped (cell colour, On now filters).
    var genre: LiveTVGenre = .none
    /// New and live markers from the guide (badges on guide cells).
    var flags: LiveTVProgrammeFlags = []

    var duration: TimeInterval { stop.timeIntervalSince(start) }

    func isAiring(at date: Date) -> Bool { start <= date && date < stop }

    /// One channel's listings ready to draw: sorted by start, repeats of the
    /// same start dropped (XMLTV files often list a programme twice, and two
    /// guide channels can map to one stream), overlaps trimmed so cells never
    /// stack, and per-channel fallback rows dropped once the guide covers the
    /// channel. The grid identifies cells by start, so starts must be unique.
    static func normalised(_ list: [LiveTVProgramme]) -> [LiveTVProgramme] {
        let valid = list.filter { $0.stop > $0.start }
        let hasGuide = valid.contains { $0.source == .xmltv }
        let sorted = (hasGuide ? valid.filter { $0.source == .xmltv } : valid)
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.stop > $1.stop }
        var result: [LiveTVProgramme] = []
        result.reserveCapacity(sorted.count)
        for programme in sorted {
            if let last = result.last {
                if programme.start == last.start { continue }
                if programme.start < last.stop { result[result.count - 1].stop = programme.start }
            }
            result.append(programme)
        }
        return result
    }
}

/// What the guide says about a programme beyond its kind: a first showing
/// (`<new/>`, `<premiere>`) or a live broadcast (`<live/>`, a "Live"
/// category, or a title such as "Live: …"). Stored as its raw value.
struct LiveTVProgrammeFlags: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let new = LiveTVProgrammeFlags(rawValue: 1 << 0)
    static let live = LiveTVProgrammeFlags(rawValue: 1 << 1)

    /// Markers in a title or sub-title: "Live: …", "LIVE …", "New: …",
    /// "… (Live)", "… [New]", "… - Live", or a sub-title that is just "Live"
    /// or "New". "Live at the Apollo" and "New Tricks" are plain titles.
    static func from(title: String) -> LiveTVProgrammeFlags {
        var flags: LiveTVProgrammeFlags = []
        let text = title.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return flags }
        let lower = text.lowercased()
        if lower == "live" || lower.hasPrefix("live:") || lower.contains("(live)") || lower.contains("[live]")
            || lower.hasSuffix(" - live") || startsWithCapitalLive(text) {
            flags.insert(.live)
        }
        if lower == "new" || lower.hasPrefix("new:") || lower.contains("(new)") || lower.contains("[new]")
            || lower.hasSuffix(" - new") {
            flags.insert(.new)
        }
        return flags
    }

    /// "LIVE Premier League", but not a guide that writes every title in
    /// capitals ("LIVE AT THE APOLLO").
    private static func startsWithCapitalLive(_ text: String) -> Bool {
        guard text.hasPrefix("LIVE ") else { return false }
        return text.dropFirst(5).contains { $0.isLowercase }
    }

    /// `title` without the markers the badges now show ("Live: Arsenal v
    /// Chelsea" → "Arsenal v Chelsea"). Unchanged when nothing matches.
    static func strippingMarkers(from title: String, flags: LiveTVProgrammeFlags) -> String {
        guard !flags.isEmpty else { return title }
        var text = title.trimmingCharacters(in: .whitespaces)
        if flags.contains(.live) {
            if text.lowercased().hasPrefix("live:") { text = String(text.dropFirst(5)) }
            else if startsWithCapitalLive(text) { text = String(text.dropFirst(5)) }
        }
        if flags.contains(.new), text.lowercased().hasPrefix("new:") { text = String(text.dropFirst(4)) }
        var tokens: [String] = []
        if flags.contains(.live) { tokens += ["(live)", "[live]"] }
        if flags.contains(.new) { tokens += ["(new)", "[new]"] }
        for token in tokens {
            while let range = text.range(of: token, options: .caseInsensitive) { text.removeSubrange(range) }
        }
        text = text.trimmingCharacters(in: .whitespaces)
        for suffix in (flags.contains(.live) ? [" - live"] : []) + (flags.contains(.new) ? [" - new"] : [])
            where text.lowercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? title : text
    }
}

extension LiveTVProgramme {
    /// The title for the guide, without the "Live:" / "New:" marker its
    /// badge already shows.
    var displayTitle: String { LiveTVProgrammeFlags.strippingMarkers(from: title, flags: flags) }
}

/// A programme's kind, from the guide's `<category>` (cell colour and the
/// guide's On now filters). Stored as its raw value.
enum LiveTVGenre: Int, CaseIterable, Sendable {
    case none = 0, news, sports, movies, kids, documentary, entertainment, music

    /// The genre an XMLTV `<category>` names (English words, which nearly
    /// every guide uses), or `.none`.
    static func from(category: String?) -> LiveTVGenre {
        guard let text = category?.lowercased(), !text.isEmpty else { return .none }
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["news", "weather", "current affairs"]) { return .news }
        if has(["sport", "football", "soccer", "racing", "golf", "tennis", "boxing", "cricket", "rugby",
                "basketball", "hockey", "f1", "motor", "darts", "snooker", "wrestling", "ufc", "athletics"]) {
            return .sports
        }
        if has(["movie", "film", "cinema", "thriller", "western"]) { return .movies }
        if has(["kid", "child", "cartoon", "animation", "family", "pre-school", "preschool", "teen"]) { return .kids }
        if has(["documentar", "nature", "history", "science", "wildlife", "travel", "factual"]) { return .documentary }
        if has(["music", "concert"]) { return .music }
        if has(["entertainment", "comedy", "drama", "series", "soap", "reality", "game show", "quiz", "talk",
                "sitcom", "lifestyle", "cookery", "food"]) {
            return .entertainment
        }
        return .none
    }
}

/// What the store remembers about an account's last syncs.
struct LiveTVAccountStatus: Equatable, Sendable {
    var accountID: String
    var status: String?
    var expiresAt: Date?
    var isTrial = false
    var maxConnections: Int?
    var activeConnections: Int?
    var serverTimeZone: String?
    /// Provider clock minus ours, from `timestamp_now`.
    var serverClockOffset: TimeInterval = 0
    var lastAccountSync: Date?
    var lastChannelSync: Date?
    var lastEPGSync: Date?
    var epgETag: String?
    var epgLastModified: String?
    /// The end of the last listing in the cached guide.
    var epgCoversUntil: Date?
    var lastError: String?
    var lastErrorAt: Date?
    /// After repeated failures nothing is requested until this date.
    var backoffUntil: Date?
    var lastManualRefresh: Date?

    init(accountID: String) { self.accountID = accountID }
}

// MARK: - Store

/// The on-device cache of everything downloaded from providers: categories,
/// channels and guide listings, plus each account's sync bookkeeping.
///
/// It lives in Caches: tvOS may purge it at any time, and a missing or
/// corrupt file is deleted and rebuilt by the next sync. The guide only
/// queries the window on screen, through indexes on channel and time.
///
/// Every write is a short transaction (one batch of rows), so guide reads
/// interleave with a sync instead of queueing behind it. A guide import
/// writes under its own generation; finishing it only moves the account's
/// active-generation pointer, and the old rows are then deleted in batches.
/// Nothing rewrites or scans the whole listings table.
actor LiveTVStore {
    static let schemaVersion = 4

    private let path: String
    /// Opened on first use, on the store's own executor and never on the
    /// main thread: opening can replay a large write-ahead log.
    private var connection: LiveTVSQLite?
    /// Each account's visible guide generation, once read.
    private var activeGenerations: [String: Int64] = [:]
    /// Matches no row: the generation of an account with no finished import.
    private static let noGeneration: Int64 = -1
    /// Rows per delete batch.
    private static let deleteBatch = 5_000
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Store")

    static func defaultPath() -> String {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("LiveTV", isDirectory: true).appendingPathComponent("livetv.sqlite").path
    }

    /// Does no I/O: the file is opened by the first call that needs it.
    init(path: String = LiveTVStore.defaultPath()) {
        self.path = path
    }

    private var db: LiveTVSQLite {
        if let connection { return connection }
        let opened = Self.openOrRebuild(path: path)
        connection = opened
        return opened
    }

    /// Opens the cache at `path`. A file that is unreadable, or was written
    /// by an older version, is deleted and started afresh.
    private static func openOrRebuild(path: String) -> LiveTVSQLite {
        if path != ":memory:" {
            let directory = (path as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }
        if let db = try? open(path: path) { return db }
        logger.error("Live TV cache unreadable or outdated; rebuilding")
        deleteFiles(path)
        // A fresh file in a writable directory opens; if even that fails,
        // fall back to memory so the app keeps working without a cache.
        if let db = try? open(path: path) { return db }
        return try! open(path: ":memory:") // fails only when out of memory
    }

    private struct OutdatedSchema: Error {}

    private static func open(path: String) throws -> LiveTVSQLite {
        let db = try LiveTVSQLite(path: path)
        try db.execute("PRAGMA journal_mode=WAL")
        try db.execute("PRAGMA synchronous=NORMAL")
        try db.execute("PRAGMA temp_store=MEMORY")
        try db.execute("PRAGMA cache_size=-8000") // 8 MB page cache, bounded
        try db.execute("PRAGMA journal_size_limit=67108864") // WAL trimmed back to 64 MB
        let version = try db.scalarInt("PRAGMA user_version") ?? 0
        if version != Int64(schemaVersion) {
            // An older layout: a fresh file is much faster than dropping big
            // tables in place, and it's only a cache.
            guard version == 0 else { throw OutdatedSchema() }
            try createSchema(db)
            try db.execute("PRAGMA user_version=\(schemaVersion)")
        }
        // No integrity scan at open (it reads the whole file, seconds on a big
        // guide); a corrupt page surfaces on first use and `guarded` rebuilds.
        return db
    }

    private static func createSchema(_ db: LiveTVSQLite) throws {
        try db.execute("""
        CREATE TABLE account_status (
            account_id TEXT PRIMARY KEY,
            status TEXT, expires_at INTEGER, is_trial INTEGER NOT NULL DEFAULT 0,
            max_connections INTEGER, active_connections INTEGER,
            server_time_zone TEXT, server_clock_offset REAL NOT NULL DEFAULT 0,
            last_account_sync INTEGER, last_channel_sync INTEGER, last_epg_sync INTEGER,
            epg_etag TEXT, epg_last_modified TEXT, epg_covers_until INTEGER,
            last_error TEXT, last_error_at INTEGER, backoff_until INTEGER, last_manual_refresh INTEGER
        );
        CREATE TABLE guide_generation (
            account_id TEXT PRIMARY KEY, gen INTEGER NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE categories (
            account_id TEXT NOT NULL, category_id TEXT NOT NULL, name TEXT NOT NULL,
            sort_index INTEGER NOT NULL, gen INTEGER NOT NULL,
            PRIMARY KEY (account_id, category_id)
        ) WITHOUT ROWID;
        CREATE TABLE channels (
            account_id TEXT NOT NULL, stream_id INTEGER NOT NULL, num INTEGER NOT NULL,
            name TEXT NOT NULL, icon TEXT, epg_id TEXT, guide_key TEXT NOT NULL, category_id TEXT,
            tv_archive INTEGER NOT NULL, archive_days INTEGER NOT NULL, is_adult INTEGER NOT NULL,
            position INTEGER NOT NULL, gen INTEGER NOT NULL,
            PRIMARY KEY (account_id, stream_id)
        ) WITHOUT ROWID;
        CREATE INDEX channels_by_category ON channels (account_id, category_id, position);
        CREATE INDEX channels_by_position ON channels (account_id, position);
        CREATE INDEX channels_by_guide_key ON channels (account_id, guide_key);
        CREATE TABLE programmes (
            account_id TEXT NOT NULL, channel_key TEXT NOT NULL,
            start INTEGER NOT NULL, stop INTEGER NOT NULL,
            title TEXT NOT NULL, subtitle TEXT, description TEXT,
            source INTEGER NOT NULL, gen INTEGER NOT NULL, genre INTEGER NOT NULL DEFAULT 0,
            flags INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX programmes_window ON programmes (account_id, channel_key, stop, start);
        CREATE INDEX programmes_gen ON programmes (account_id, gen);
        CREATE TABLE fallback_fetches (
            account_id TEXT NOT NULL, stream_id INTEGER NOT NULL, fetched_at INTEGER NOT NULL,
            PRIMARY KEY (account_id, stream_id)
        ) WITHOUT ROWID;
        """)
    }

    private static func deleteFiles(_ path: String) {
        guard path != ":memory:" else { return }
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
    }

    /// Runs `body`; on a corruption error, wipes the cache (the next call
    /// opens a fresh file and the next sync refills it) and rethrows.
    private func guarded<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as LiveTVSQLiteError where error.isCorruption {
            Self.logger.error("Live TV cache corrupt (\(error.description, privacy: .public)); rebuilding")
            connection = nil // closes the file
            activeGenerations = [:]
            Self.deleteFiles(path)
            throw error
        }
    }

    /// Closes the file (tests, and before deleting the cache). Later calls
    /// work on an empty in-memory store.
    func close() {
        connection = Self.openOrRebuild(path: ":memory:")
        activeGenerations = [:]
    }

    /// Folds the write-ahead log back into the file and trims it, after a
    /// big write such as a guide import.
    func checkpoint() {
        try? guarded { try db.execute("PRAGMA wal_checkpoint(TRUNCATE)") }
    }

    /// Deletes rows matching `condition` a batch at a time, letting other
    /// work (guide reads) run between batches.
    private func deleteInBatches(_ table: String, where condition: String, _ values: [LiveTVSQLValue]) async throws {
        let sql = "DELETE FROM \(table) WHERE rowid IN (SELECT rowid FROM \(table) WHERE \(condition) LIMIT \(Self.deleteBatch))"
        while true {
            let removed = try guarded { () -> Int in
                try db.run(sql, values)
                return db.changes
            }
            if removed < Self.deleteBatch { return }
            await Task.yield()
        }
    }

    // MARK: Account status

    func status(for accountID: String) throws -> LiveTVAccountStatus {
        try guarded {
            try db.query("""
            SELECT status, expires_at, is_trial, max_connections, active_connections, server_time_zone,
                   server_clock_offset, last_account_sync, last_channel_sync, last_epg_sync, epg_etag,
                   epg_last_modified, epg_covers_until, last_error, last_error_at, backoff_until,
                   last_manual_refresh
            FROM account_status WHERE account_id = ?
            """, [.text(accountID)]) { row in
                var s = LiveTVAccountStatus(accountID: accountID)
                s.status = row.optionalText(0)
                s.expiresAt = row.optionalDate(1)
                s.isTrial = row.bool(2)
                s.maxConnections = row.optionalInt(3)
                s.activeConnections = row.optionalInt(4)
                s.serverTimeZone = row.optionalText(5)
                s.serverClockOffset = row.double(6)
                s.lastAccountSync = row.optionalDate(7)
                s.lastChannelSync = row.optionalDate(8)
                s.lastEPGSync = row.optionalDate(9)
                s.epgETag = row.optionalText(10)
                s.epgLastModified = row.optionalText(11)
                s.epgCoversUntil = row.optionalDate(12)
                s.lastError = row.optionalText(13)
                s.lastErrorAt = row.optionalDate(14)
                s.backoffUntil = row.optionalDate(15)
                s.lastManualRefresh = row.optionalDate(16)
                return s
            }.first ?? LiveTVAccountStatus(accountID: accountID)
        }
    }

    func updateStatus(_ accountID: String, _ change: (inout LiveTVAccountStatus) -> Void) throws {
        var s = try status(for: accountID)
        change(&s)
        try guarded {
            try db.run("""
            INSERT OR REPLACE INTO account_status (account_id, status, expires_at, is_trial, max_connections,
                active_connections, server_time_zone, server_clock_offset, last_account_sync, last_channel_sync,
                last_epg_sync, epg_etag, epg_last_modified, epg_covers_until, last_error, last_error_at,
                backoff_until, last_manual_refresh)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [
                .text(accountID), .optionalText(s.status), .optionalDate(s.expiresAt), .bool(s.isTrial),
                .optionalInt(s.maxConnections), .optionalInt(s.activeConnections), .optionalText(s.serverTimeZone),
                .double(s.serverClockOffset), .optionalDate(s.lastAccountSync), .optionalDate(s.lastChannelSync),
                .optionalDate(s.lastEPGSync), .optionalText(s.epgETag), .optionalText(s.epgLastModified),
                .optionalDate(s.epgCoversUntil), .optionalText(s.lastError), .optionalDate(s.lastErrorAt),
                .optionalDate(s.backoffUntil), .optionalDate(s.lastManualRefresh),
            ])
        }
    }

    /// Drops everything cached for an account (after it is removed or its
    /// login changes). Listings go in batches; the rest is small.
    func removeAccount(_ accountID: String) async throws {
        try guarded {
            try db.transaction {
                for table in ["account_status", "guide_generation", "categories", "channels", "fallback_fetches"] {
                    try db.run("DELETE FROM \(table) WHERE account_id = ?", [.text(accountID)])
                }
            }
        }
        activeGenerations[accountID] = nil
        try await deleteInBatches("programmes", where: "account_id = ?", [.text(accountID)])
        checkpoint()
    }

    // MARK: Categories and channels

    /// Replaces the account's categories and channels. Written in batches
    /// with a yield between them, so guide reads interleave with a big sync;
    /// rows of the previous sync stay readable until the new set is complete.
    func replaceLineup(
        accountID: String,
        categories: [XtreamCategory],
        streams: [XtreamLiveStream],
        batchSize: Int = 2_000
    ) async throws {
        let gen = Int64(Date().timeIntervalSince1970 * 1000)
        try guarded {
            try db.transaction {
                for (index, category) in categories.enumerated() {
                    try db.run("""
                    INSERT OR REPLACE INTO categories (account_id, category_id, name, sort_index, gen)
                    VALUES (?,?,?,?,?)
                    """, [.text(accountID), .text(category.id), .text(category.name), .integer(index), .int(gen)])
                }
            }
        }
        var offset = 0
        while offset < streams.count {
            if Task.isCancelled { throw CancellationError() }
            let batch = streams[offset..<min(offset + batchSize, streams.count)]
            try guarded {
                try db.transaction {
                    for (index, s) in zip(batch.indices, batch) {
                        try db.run("""
                        INSERT OR REPLACE INTO channels (account_id, stream_id, num, name, icon, epg_id, guide_key,
                            category_id, tv_archive, archive_days, is_adult, position, gen)
                        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
                        """, [
                            .text(accountID), .integer(s.streamID), .integer(s.number), .text(s.name),
                            .optionalText(s.iconURL), .optionalText(s.epgChannelID),
                            .text(LiveTVChannel.guideKey(epgChannelID: s.epgChannelID, streamID: s.streamID)),
                            .optionalText(s.categoryID), .bool(s.hasArchive), .integer(s.archiveDays),
                            .bool(s.isAdult), .integer(index), .int(gen),
                        ])
                    }
                }
            }
            offset += batchSize
            await Task.yield()
        }
        try guarded {
            try db.transaction {
                try db.run("DELETE FROM channels WHERE account_id = ? AND gen <> ?", [.text(accountID), .int(gen)])
                try db.run("DELETE FROM categories WHERE account_id = ? AND gen <> ?", [.text(accountID), .int(gen)])
            }
        }
    }

    /// Categories in provider order with their channel counts. Empty
    /// categories are left out.
    func categories(accountID: String) throws -> [LiveTVCategory] {
        try guarded {
            try db.query("""
            SELECT c.category_id, c.name, c.sort_index, COUNT(ch.stream_id)
            FROM categories c JOIN channels ch
              ON ch.account_id = c.account_id AND ch.category_id = c.category_id
            WHERE c.account_id = ?
            GROUP BY c.category_id ORDER BY c.sort_index
            """, [.text(accountID)]) { row in
                LiveTVCategory(
                    accountID: accountID, id: row.text(0), name: row.text(1),
                    sortIndex: row.int(2), channelCount: row.int(3)
                )
            }
        }
    }

    private static let channelColumns =
        "stream_id, num, name, icon, epg_id, category_id, tv_archive, archive_days, is_adult"

    private func channel(_ row: LiveTVSQLRow, accountID: String) -> LiveTVChannel {
        LiveTVChannel(
            accountID: accountID, streamID: row.int(0), number: row.int(1), name: row.text(2),
            iconURL: row.optionalText(3), epgChannelID: row.optionalText(4), categoryID: row.optionalText(5),
            hasArchive: row.bool(6), archiveDays: row.int(7), isAdult: row.bool(8)
        )
    }

    /// One category's channels in the provider's order.
    func channels(accountID: String, categoryID: String) throws -> [LiveTVChannel] {
        try guarded {
            try db.query("""
            SELECT \(Self.channelColumns) FROM channels
            WHERE account_id = ? AND category_id = ? ORDER BY position
            """, [.text(accountID), .text(categoryID)]) { channel($0, accountID: accountID) }
        }
    }

    /// Every channel of the account in the provider's order ("All Channels").
    func allChannels(accountID: String) throws -> [LiveTVChannel] {
        try guarded {
            try db.query("""
            SELECT \(Self.channelColumns) FROM channels WHERE account_id = ? ORDER BY position
            """, [.text(accountID)]) { channel($0, accountID: accountID) }
        }
    }

    /// The given channels, in the order of `streamIDs` (favourites).
    func channels(accountID: String, streamIDs: [Int]) throws -> [LiveTVChannel] {
        guard !streamIDs.isEmpty else { return [] }
        var found: [Int: LiveTVChannel] = [:]
        for chunk in stride(from: 0, to: streamIDs.count, by: 500).map({ Array(streamIDs[$0..<min($0 + 500, streamIDs.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            var values: [LiveTVSQLValue] = [.text(accountID)]
            values.append(contentsOf: chunk.map { LiveTVSQLValue.integer($0) })
            let rows = try guarded {
                try db.query(
                    "SELECT \(Self.channelColumns) FROM channels WHERE account_id = ? AND stream_id IN (\(marks))",
                    values
                ) { channel($0, accountID: accountID) }
            }
            for row in rows { found[row.streamID] = row }
        }
        var seen = Set<Int>()
        return streamIDs.compactMap { id in seen.insert(id).inserted ? found[id] : nil }
    }

    func channelCount(accountID: String) throws -> Int {
        try guarded { Int(try db.scalarInt("SELECT COUNT(*) FROM channels WHERE account_id = ?", [.text(accountID)]) ?? 0) }
    }

    /// Guide keys of every channel, for filtering the XMLTV import.
    func guideKeys(accountID: String) throws -> Set<String> {
        try guarded {
            Set(try db.query("SELECT DISTINCT guide_key FROM channels WHERE account_id = ?", [.text(accountID)]) {
                $0.text(0)
            })
        }
    }

    // MARK: Guide generations

    /// The generation whose rows the guide shows (fallback rows, generation
    /// 0, always show).
    private func activeGeneration(_ accountID: String) throws -> Int64 {
        if let known = activeGenerations[accountID] { return known }
        let gen = try guarded {
            try db.scalarInt("SELECT gen FROM guide_generation WHERE account_id = ?", [.text(accountID)])
        } ?? Self.noGeneration
        activeGenerations[accountID] = gen
        return gen
    }

    /// A new import generation. Rows written under it stay invisible to
    /// `programmes` until `finishGuideImport` makes it the active one.
    func beginGuideImport() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    func insertProgrammes(_ batch: [LiveTVProgramme], accountID: String, generation: Int64) throws {
        guard !batch.isEmpty else { return }
        try guarded {
            try db.transaction {
                for p in batch {
                    try db.run("""
                    INSERT INTO programmes (account_id, channel_key, start, stop, title, subtitle, description, source, gen, genre, flags)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?)
                    """, [
                        .text(accountID), .text(p.channelKey), .date(p.start), .date(p.stop), .text(p.title),
                        .optionalText(p.subtitle), .optionalText(p.description), .integer(p.source.rawValue),
                        .int(generation), .integer(p.genre.rawValue), .integer(p.flags.rawValue),
                    ])
                }
            }
        }
    }

    /// Makes the imported generation the live guide (one small write), then
    /// deletes the previous one in batches. Per-channel fallback rows stay;
    /// `programmes` prefers guide rows where both exist.
    func finishGuideImport(accountID: String, generation: Int64) async throws {
        try guarded {
            try db.run("INSERT OR REPLACE INTO guide_generation (account_id, gen) VALUES (?,?)",
                       [.text(accountID), .int(generation)])
        }
        activeGenerations[accountID] = generation
        try await collectGuideGarbage(accountID: accountID)
    }

    /// Discards an unfinished import (cancelled or failed); the old guide stays.
    func abandonGuideImport(accountID: String, generation: Int64) async throws {
        guard try generation != activeGeneration(accountID) else { return }
        try await deleteInBatches("programmes", where: "account_id = ? AND gen = ?", [.text(accountID), .int(generation)])
    }

    /// Deletes listings of every generation except the active one and the
    /// fallback rows: replaced guides, and imports cut short when the app
    /// was closed. Run before and after each import.
    func collectGuideGarbage(accountID: String) async throws {
        let keep = try activeGeneration(accountID)
        try await deleteInBatches("programmes", where: "account_id = ? AND gen <> 0 AND gen <> ?",
                                  [.text(accountID), .int(keep)])
    }

    // MARK: Guide reads

    /// Listings for the given channels overlapping `from..<to`, keyed by
    /// guide key, normalised (see `LiveTVProgramme.normalised`). Only the
    /// visible window is read.
    func programmes(accountID: String, channelKeys: [String], from: Date, to: Date) throws -> [String: [LiveTVProgramme]] {
        guard !channelKeys.isEmpty else { return [:] }
        let gen = try activeGeneration(accountID)
        var result: [String: [LiveTVProgramme]] = [:]
        let unique = Array(Set(channelKeys))
        for chunk in stride(from: 0, to: unique.count, by: 200).map({ Array(unique[$0..<min($0 + 200, unique.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            var values: [LiveTVSQLValue] = [.text(accountID)]
            values.append(contentsOf: chunk.map { LiveTVSQLValue.text($0) })
            values.append(.date(from))
            values.append(.date(to))
            values.append(.int(gen))
            // `+gen` keeps SQLite on the channel/time index: without it the
            // planner may pick the generation index and walk the whole guide
            // (hundreds of milliseconds on a big one, for 12 rows).
            let rows = try guarded {
                try db.query("""
                SELECT channel_key, start, stop, title, subtitle, description, source, genre, flags FROM programmes
                WHERE account_id = ? AND channel_key IN (\(marks)) AND stop > ? AND start < ? AND +gen IN (0, ?)
                """, values) { row in
                    LiveTVProgramme(
                        channelKey: row.text(0), start: row.date(1), stop: row.date(2), title: row.text(3),
                        subtitle: row.optionalText(4), description: row.optionalText(5),
                        source: LiveTVProgramme.Source(rawValue: row.int(6)) ?? .xmltv,
                        genre: LiveTVGenre(rawValue: row.int(7)) ?? .none,
                        flags: LiveTVProgrammeFlags(rawValue: row.int(8))
                    )
                }
            }
            for p in rows { result[p.channelKey, default: []].append(p) }
        }
        return result.mapValues(LiveTVProgramme.normalised)
    }

    /// The end of the last listing in the live guide.
    func guideCoverageEnd(accountID: String) throws -> Date? {
        let gen = try activeGeneration(accountID)
        return try guarded {
            try db.scalarInt("SELECT MAX(stop) FROM programmes WHERE account_id = ? AND gen = ? AND source = 0",
                             [.text(accountID), .int(gen)]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        }
    }

    /// Visible listings (tests and diagnostics; counts index entries only).
    func programmeCount(accountID: String) throws -> Int {
        let gen = try activeGeneration(accountID)
        return try guarded {
            Int(try db.scalarInt("SELECT COUNT(*) FROM programmes WHERE account_id = ? AND gen IN (0, ?)",
                                 [.text(accountID), .int(gen)]) ?? 0)
        }
    }

    /// Whether the account has any visible listing (one index probe).
    func hasGuide(accountID: String) throws -> Bool {
        let gen = try activeGeneration(accountID)
        return try guarded {
            try db.scalarInt("SELECT 1 FROM programmes WHERE account_id = ? AND gen IN (0, ?) LIMIT 1",
                             [.text(accountID), .int(gen)]) != nil
        }
    }

    /// Programmes whose title contains `title` that end after `from`, with a
    /// channel each (one per programme where channels share a guide), the
    /// ones airing at `now` first, then those coming up, then the past.
    /// Reads the account's listings once; Search calls it after a pause in
    /// typing, not on every key.
    func searchProgrammes(accountID: String, title: String, from: Date, now: Date, limit: Int)
        throws -> [(LiveTVChannel, LiveTVProgramme)] {
        let gen = try activeGeneration(accountID)
        let escaped = title.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return try guarded {
            try db.query("""
            SELECT c.stream_id, c.num, c.name, c.icon, c.epg_id, c.category_id, c.tv_archive, c.archive_days, c.is_adult,
                   p.channel_key, p.start, p.stop, p.title, p.subtitle, p.description, p.source, p.genre, p.flags
            FROM programmes p JOIN channels c ON c.account_id = p.account_id AND c.guide_key = p.channel_key
            WHERE p.account_id = ? AND p.stop > ? AND +p.gen IN (0, ?) AND p.title LIKE ? ESCAPE '\\'
            GROUP BY p.channel_key, p.start
            ORDER BY CASE WHEN p.start <= ? THEN (CASE WHEN p.stop > ? THEN 0 ELSE 2 END) ELSE 1 END, p.start
            LIMIT ?
            """, [.text(accountID), .date(from), .int(gen), .text("%\(escaped)%"), .date(now), .date(now),
                  .integer(limit)]) { row in
                (channel(row, accountID: accountID),
                 LiveTVProgramme(channelKey: row.text(9), start: row.date(10), stop: row.date(11), title: row.text(12),
                                 subtitle: row.optionalText(13), description: row.optionalText(14),
                                 source: LiveTVProgramme.Source(rawValue: row.int(15)) ?? .xmltv,
                                 genre: LiveTVGenre(rawValue: row.int(16)) ?? .none,
                                 flags: LiveTVProgrammeFlags(rawValue: row.int(17))))
            }
        }
    }

    /// Guide keys with a programme of `genre` airing at `now` (the guide's
    /// On now filters).
    func keysAiring(accountID: String, genre: LiveTVGenre, at now: Date) throws -> Set<String> {
        let gen = try activeGeneration(accountID)
        return try guarded {
            Set(try db.query("""
            SELECT DISTINCT channel_key FROM programmes
            WHERE account_id = ? AND genre = ? AND start <= ? AND stop > ? AND +gen IN (0, ?)
            """, [.text(accountID), .integer(genre.rawValue), .date(now), .date(now), .int(gen)]) { $0.text(0) })
        }
    }

    /// Which of `keys` have any visible listing ("Hide channels with no guide
    /// data"). One index probe per key, with a pause every thousand so guide
    /// reads keep flowing on a very large lineup.
    func keysWithListings(accountID: String, keys: Set<String>) async throws -> Set<String> {
        let gen = try activeGeneration(accountID)
        var found = Set<String>()
        for (index, key) in keys.enumerated() {
            let has = try guarded {
                try db.scalarInt("SELECT 1 FROM programmes WHERE account_id = ? AND channel_key = ? AND +gen IN (0, ?) LIMIT 1",
                                 [.text(accountID), .text(key), .int(gen)]) != nil
            }
            if has { found.insert(key) }
            if index % 1_000 == 999 { await Task.yield() }
        }
        return found
    }

    /// Whether a channel has any listing overlapping the window.
    func hasListings(accountID: String, channelKey: String, from: Date, to: Date) throws -> Bool {
        let gen = try activeGeneration(accountID)
        return try guarded {
            (try db.scalarInt("""
            SELECT 1 FROM programmes
            WHERE account_id = ? AND channel_key = ? AND stop > ? AND start < ? AND +gen IN (0, ?)
            LIMIT 1
            """, [.text(accountID), .text(channelKey), .date(from), .date(to), .int(gen)])) != nil
        }
    }

    // MARK: Per-channel fallback

    /// Replaces a channel's fallback listings with a fresh per-channel answer.
    func replaceFallbackListings(
        _ listings: [LiveTVProgramme], accountID: String, streamID: Int, channelKey: String, fetchedAt: Date
    ) throws {
        try guarded {
            try db.transaction {
                try db.run("DELETE FROM programmes WHERE account_id = ? AND channel_key = ? AND source = 1",
                           [.text(accountID), .text(channelKey)])
                for p in listings {
                    try db.run("""
                    INSERT INTO programmes (account_id, channel_key, start, stop, title, subtitle, description, source, gen)
                    VALUES (?,?,?,?,?,?,?,1,0)
                    """, [
                        .text(accountID), .text(channelKey), .date(p.start), .date(p.stop), .text(p.title),
                        .optionalText(p.subtitle), .optionalText(p.description),
                    ])
                }
                try db.run("INSERT OR REPLACE INTO fallback_fetches (account_id, stream_id, fetched_at) VALUES (?,?,?)",
                           [.text(accountID), .integer(streamID), .date(fetchedAt)])
            }
        }
    }

    func lastFallbackFetch(accountID: String, streamID: Int) throws -> Date? {
        try guarded {
            try db.scalarInt("SELECT fetched_at FROM fallback_fetches WHERE account_id = ? AND stream_id = ?",
                             [.text(accountID), .integer(streamID)]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        }
    }

    /// Drops fallback listings that ended before `before`. Guide rows go
    /// with their generation when the next import replaces it.
    func pruneProgrammes(accountID: String, before: Date) throws {
        try guarded {
            try db.run("DELETE FROM programmes WHERE account_id = ? AND gen = 0 AND stop < ?",
                       [.text(accountID), .date(before)])
        }
    }
}
#endif
