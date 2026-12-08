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

    var duration: TimeInterval { stop.timeIntervalSince(start) }

    func isAiring(at date: Date) -> Bool { start <= date && date < stop }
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
actor LiveTVStore {
    static let schemaVersion = 1

    private var db: LiveTVSQLite
    private let path: String
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Store")

    static func defaultPath() -> String {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = caches.appendingPathComponent("LiveTV", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("livetv.sqlite").path
    }

    /// Opens the cache at `path`, rebuilding it when it is unreadable.
    init(path: String = LiveTVStore.defaultPath()) {
        self.path = path
        if let db = try? Self.open(path: path) {
            self.db = db
        } else {
            Self.logger.error("Live TV cache unreadable; rebuilding")
            Self.deleteFiles(path)
            // A fresh file in a writable directory opens; if even that fails,
            // fall back to memory so the app keeps working without a cache.
            self.db = (try? Self.open(path: path)) ?? (try! Self.open(path: ":memory:"))
        }
    }

    private static func open(path: String) throws -> LiveTVSQLite {
        let db = try LiveTVSQLite(path: path)
        try db.execute("PRAGMA journal_mode=WAL")
        try db.execute("PRAGMA synchronous=NORMAL")
        try db.execute("PRAGMA temp_store=MEMORY")
        try db.execute("PRAGMA cache_size=-8000") // 8 MB page cache, bounded
        let version = try db.scalarInt("PRAGMA user_version") ?? 0
        if version != Int64(schemaVersion) {
            try dropAll(db)
            try createSchema(db)
            try db.execute("PRAGMA user_version=\(schemaVersion)")
        }
        // No integrity scan at open (it reads the whole file, seconds on a big
        // guide); a corrupt page surfaces on first use and `guarded` rebuilds.
        return db
    }

    private static func dropAll(_ db: LiveTVSQLite) throws {
        for table in ["account_status", "categories", "channels", "programmes", "fallback_fetches"] {
            try db.execute("DROP TABLE IF EXISTS \(table)")
        }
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
        CREATE TABLE categories (
            account_id TEXT NOT NULL, category_id TEXT NOT NULL, name TEXT NOT NULL,
            sort_index INTEGER NOT NULL, gen INTEGER NOT NULL,
            PRIMARY KEY (account_id, category_id)
        ) WITHOUT ROWID;
        CREATE TABLE channels (
            account_id TEXT NOT NULL, stream_id INTEGER NOT NULL, num INTEGER NOT NULL,
            name TEXT NOT NULL, icon TEXT, epg_id TEXT, guide_key TEXT NOT NULL, category_id TEXT,
            tv_archive INTEGER NOT NULL, archive_days INTEGER NOT NULL, is_adult INTEGER NOT NULL,
            gen INTEGER NOT NULL,
            PRIMARY KEY (account_id, stream_id)
        ) WITHOUT ROWID;
        CREATE INDEX channels_by_category ON channels (account_id, category_id, num, name);
        CREATE INDEX channels_by_guide_key ON channels (account_id, guide_key);
        CREATE TABLE programmes (
            account_id TEXT NOT NULL, channel_key TEXT NOT NULL,
            start INTEGER NOT NULL, stop INTEGER NOT NULL,
            title TEXT NOT NULL, subtitle TEXT, description TEXT,
            source INTEGER NOT NULL, gen INTEGER NOT NULL
        );
        CREATE INDEX programmes_window ON programmes (account_id, channel_key, stop, start);
        CREATE TABLE fallback_fetches (
            account_id TEXT NOT NULL, stream_id INTEGER NOT NULL, fetched_at INTEGER NOT NULL,
            PRIMARY KEY (account_id, stream_id)
        ) WITHOUT ROWID;
        """)
    }

    private static func deleteFiles(_ path: String) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
    }

    /// Runs `body`; on a corruption error, wipes the cache so the next sync
    /// rebuilds it, and rethrows.
    private func guarded<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as LiveTVSQLiteError where error.isCorruption {
            Self.logger.error("Live TV cache corrupt (\(error.description, privacy: .public)); rebuilding")
            Self.deleteFiles(path)
            db = (try? Self.open(path: path)) ?? (try! Self.open(path: ":memory:"))
            throw error
        }
    }

    /// Closes the file (tests, and before deleting the cache). Later calls
    /// work on an empty in-memory store.
    func close() {
        db = try! Self.open(path: ":memory:")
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

    /// Drops everything cached for an account (after it is removed).
    func removeAccount(_ accountID: String) throws {
        try guarded {
            try db.transaction {
                for table in ["account_status", "categories", "channels", "programmes", "fallback_fetches"] {
                    try db.run("DELETE FROM \(table) WHERE account_id = ?", [.text(accountID)])
                }
            }
        }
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
                    for s in batch {
                        try db.run("""
                        INSERT OR REPLACE INTO channels (account_id, stream_id, num, name, icon, epg_id, guide_key,
                            category_id, tv_archive, archive_days, is_adult, gen)
                        VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
                        """, [
                            .text(accountID), .integer(s.streamID), .integer(s.number), .text(s.name),
                            .optionalText(s.iconURL), .optionalText(s.epgChannelID),
                            .text(LiveTVChannel.guideKey(epgChannelID: s.epgChannelID, streamID: s.streamID)),
                            .optionalText(s.categoryID), .bool(s.hasArchive), .integer(s.archiveDays),
                            .bool(s.isAdult), .int(gen),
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

    /// One category's channels by number.
    func channels(accountID: String, categoryID: String) throws -> [LiveTVChannel] {
        try guarded {
            try db.query("""
            SELECT \(Self.channelColumns) FROM channels
            WHERE account_id = ? AND category_id = ? ORDER BY num, name
            """, [.text(accountID), .text(categoryID)]) { channel($0, accountID: accountID) }
        }
    }

    /// Every channel of the account by number ("All Channels").
    func allChannels(accountID: String) throws -> [LiveTVChannel] {
        try guarded {
            try db.query("""
            SELECT \(Self.channelColumns) FROM channels WHERE account_id = ? ORDER BY num, name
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
        return streamIDs.compactMap { found[$0] }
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

    // MARK: Guide

    /// A new import generation. Rows written under it stay invisible to
    /// `programmes` until `finishGuideImport` swaps them in.
    func beginGuideImport() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    func insertProgrammes(_ batch: [LiveTVProgramme], accountID: String, generation: Int64) throws {
        guard !batch.isEmpty else { return }
        try guarded {
            try db.transaction {
                for p in batch {
                    try db.run("""
                    INSERT INTO programmes (account_id, channel_key, start, stop, title, subtitle, description, source, gen)
                    VALUES (?,?,?,?,?,?,?,?,?)
                    """, [
                        .text(accountID), .text(p.channelKey), .date(p.start), .date(p.stop), .text(p.title),
                        .optionalText(p.subtitle), .optionalText(p.description), .integer(p.source.rawValue),
                        .int(-generation),
                    ])
                }
            }
        }
    }

    /// Makes the imported generation the live guide and drops the old one.
    /// Rows from the per-channel fallback survive for channels the new guide
    /// still does not cover.
    func finishGuideImport(accountID: String, generation: Int64) throws {
        try guarded {
            try db.transaction {
                try db.run("""
                DELETE FROM programmes WHERE account_id = ? AND gen >= 0 AND (source = 0 OR channel_key IN
                    (SELECT DISTINCT channel_key FROM programmes WHERE account_id = ? AND gen = ?))
                """, [.text(accountID), .text(accountID), .int(-generation)])
                try db.run("UPDATE programmes SET gen = ? WHERE account_id = ? AND gen = ?",
                           [.int(generation), .text(accountID), .int(-generation)])
            }
        }
    }

    /// Discards an unfinished import (cancelled or failed); the old guide stays.
    func abandonGuideImport(accountID: String, generation: Int64) throws {
        try guarded {
            try db.run("DELETE FROM programmes WHERE account_id = ? AND gen = ?", [.text(accountID), .int(-generation)])
        }
    }

    /// Listings for the given channels overlapping `from..<to`, keyed by
    /// guide key and sorted by start. Only the visible window is read.
    func programmes(accountID: String, channelKeys: [String], from: Date, to: Date) throws -> [String: [LiveTVProgramme]] {
        guard !channelKeys.isEmpty else { return [:] }
        var result: [String: [LiveTVProgramme]] = [:]
        let unique = Array(Set(channelKeys))
        for chunk in stride(from: 0, to: unique.count, by: 200).map({ Array(unique[$0..<min($0 + 200, unique.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            var values: [LiveTVSQLValue] = [.text(accountID)]
            values.append(contentsOf: chunk.map { LiveTVSQLValue.text($0) })
            values.append(.date(from))
            values.append(.date(to))
            let rows = try guarded {
                try db.query("""
                SELECT channel_key, start, stop, title, subtitle, description, source FROM programmes
                WHERE account_id = ? AND gen >= 0 AND channel_key IN (\(marks)) AND stop > ? AND start < ?
                ORDER BY channel_key, start
                """, values) { row in
                    LiveTVProgramme(
                        channelKey: row.text(0), start: row.date(1), stop: row.date(2), title: row.text(3),
                        subtitle: row.optionalText(4), description: row.optionalText(5),
                        source: LiveTVProgramme.Source(rawValue: row.int(6)) ?? .xmltv
                    )
                }
            }
            for p in rows { result[p.channelKey, default: []].append(p) }
        }
        return result
    }

    /// The end of the last listing in the live guide.
    func guideCoverageEnd(accountID: String) throws -> Date? {
        try guarded {
            try db.scalarInt("SELECT MAX(stop) FROM programmes WHERE account_id = ? AND gen >= 0 AND source = 0",
                             [.text(accountID)]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        }
    }

    func programmeCount(accountID: String) throws -> Int {
        try guarded {
            Int(try db.scalarInt("SELECT COUNT(*) FROM programmes WHERE account_id = ? AND gen >= 0",
                                 [.text(accountID)]) ?? 0)
        }
    }

    /// Whether a channel has any listing overlapping the window.
    func hasListings(accountID: String, channelKey: String, from: Date, to: Date) throws -> Bool {
        try guarded {
            (try db.scalarInt("""
            SELECT 1 FROM programmes WHERE account_id = ? AND gen >= 0 AND channel_key = ? AND stop > ? AND start < ?
            LIMIT 1
            """, [.text(accountID), .text(channelKey), .date(from), .date(to)])) != nil
        }
    }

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

    /// Drops listings that ended before `before`.
    func pruneProgrammes(accountID: String, before: Date) throws {
        try guarded {
            try db.run("DELETE FROM programmes WHERE account_id = ? AND stop < ?", [.text(accountID), .date(before)])
        }
    }
}
#endif
