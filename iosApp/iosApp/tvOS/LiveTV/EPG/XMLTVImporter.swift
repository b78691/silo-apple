#if os(tvOS)
import Foundation

/// Imports a downloaded XMLTV file into the store: read in 1 MB chunks,
/// gunzipped on the fly when needed, parsed as a stream, filtered to the
/// account's channels and the guide window, and written in batches.
///
/// Peak memory is one chunk, its decompressed output, one batch and the
/// parser's partial element: a few megabytes whatever the file size.
struct XMLTVImporter {
    struct Result: Equatable {
        var programmesWritten = 0
        var programmesSkipped = 0
        var channelsMatchedByName = 0
        var bytesRead: Int64 = 0
        var coverageEnd: Date?
    }

    let store: LiveTVStore
    let accountID: String
    /// Guide keys of the account's channels (lowercased XMLTV ids).
    let wantedKeys: Set<String>
    /// Normalised channel name → guide keys, for channels the provider gave
    /// no `epg_channel_id`. Matched against `<display-name>`.
    let namesWithoutGuideID: [String: [String]]
    let window: DateInterval
    /// Added to every listing time (the "EPG time offset" setting).
    let timeOffset: TimeInterval
    var chunkSize = 1024 * 1024
    var batchSize = 2_000
    /// Reports bytes read so far (for progress UI).
    var progress: (@Sendable (Int64) -> Void)?

    /// "BBC One HD" → "bbcone": quality tags and punctuation dropped, for
    /// matching channel names. Runs once per channel on both sides of an
    /// import, so the expression is compiled once.
    static func normalisedName(_ name: String) -> String {
        let lowered = name.lowercased()
        let stripped = qualityTags.stringByReplacingMatches(
            in: lowered, range: NSRange(lowered.startIndex..., in: lowered), withTemplate: ""
        )
        return String(stripped.unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    private static let qualityTags = try! NSRegularExpression(pattern: "\\b(hd|fhd|uhd|4k|sd|hevc)\\b")

    static func genre(for category: String?, cache: inout [String: LiveTVGenre]) -> LiveTVGenre {
        guard let category else { return .none }
        if let known = cache[category] { return known }
        let genre = LiveTVGenre.from(category: category)
        if cache.count < 2_000 { cache[category] = genre }
        return genre
    }

    func run(file: URL) async throws -> Result {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }

        let parser = XMLTVStreamParser()
        // Rows of an import cut short (the app was closed mid-way) go first.
        try await store.collectGuideGarbage(accountID: accountID)
        let generation = await store.beginGuideImport()
        var result = Result()
        var batch: [LiveTVProgramme] = []
        batch.reserveCapacity(batchSize)
        // Filled as each <channel> is parsed, so the parser's filter sees a
        // name match before that channel's first programme, even in the
        // same chunk.
        let names = NameMatches()
        let wantedKeys = self.wantedKeys
        let namesWithoutGuideID = self.namesWithoutGuideID
        let window = self.window
        let timeOffset = self.timeOffset
        parser.keepProgramme = { channelID, start, stop in
            guard stop.addingTimeInterval(timeOffset) > window.start,
                  start.addingTimeInterval(timeOffset) < window.end
            else { return false }
            let key = channelID.lowercased()
            return wantedKeys.contains(key) || names.mapped[key] != nil
        }
        // A guide repeats a handful of category names: map each once.
        var genreCache: [String: LiveTVGenre] = [:]
        var gzip: GzipDecoder?
        var firstChunk = true
        var lastLoggedBytes: Int64 = 0

        do {
            while true {
                if Task.isCancelled { throw CancellationError() }
                // Read, decompress and parse one chunk inside its own pool so
                // nothing it allocated outlives the chunk.
                let (records, done): ([XMLTVStreamParser.Event], Bool) = try autoreleasepool {
                    let data = try handle.read(upToCount: chunkSize) ?? Data()
                    result.bytesRead += Int64(data.count)
                    var events: [XMLTVStreamParser.Event] = []
                    let collect: (XMLTVStreamParser.Event) -> Void = { event in
                        guard case .channel(let id, let displayName) = event else {
                            events.append(event)
                            return
                        }
                        let key = id.lowercased()
                        guard !wantedKeys.contains(key), let displayName,
                              let keys = namesWithoutGuideID[Self.normalisedName(displayName)]
                        else { return }
                        names.mapped[key] = keys
                        names.matchedChannels += keys.count
                    }
                    if firstChunk {
                        firstChunk = false
                        if GzipDecoder.isGzip(data) { gzip = try GzipDecoder() }
                    }
                    if data.isEmpty {
                        if let gzip { try gzip.finish { parser.feed($0, handler: collect) } }
                        parser.finish(handler: collect)
                        return (events, true)
                    }
                    if let gzip {
                        try gzip.decompress(data) { parser.feed($0, handler: collect) }
                    } else {
                        try data.withUnsafeBytes { parser.feed($0, handler: collect) }
                    }
                    return (events, false)
                }

                for event in records {
                    switch event {
                    case .channel:
                        continue // handled as parsed, in `collect`
                    case .programme(let record):
                        let key = record.channelID.lowercased()
                        let targets: [String]
                        if wantedKeys.contains(key) { targets = [key] }
                        else if let mapped = names.mapped[key] { targets = mapped }
                        else {
                            result.programmesSkipped += 1
                            continue
                        }
                        let start = record.start.addingTimeInterval(timeOffset)
                        let stop = record.stop.addingTimeInterval(timeOffset)
                        guard stop > window.start, start < window.end else {
                            result.programmesSkipped += 1
                            continue
                        }
                        let genre = Self.genre(for: record.category, cache: &genreCache)
                        for target in targets {
                            batch.append(LiveTVProgramme(
                                channelKey: target, start: start, stop: stop, title: record.title,
                                subtitle: record.subtitle, description: record.description, source: .xmltv,
                                genre: genre, flags: record.flags
                            ))
                        }
                        if result.coverageEnd.map({ stop > $0 }) ?? true { result.coverageEnd = stop }
                    }
                    if batch.count >= batchSize {
                        try await store.insertProgrammes(batch, accountID: accountID, generation: generation)
                        result.programmesWritten += batch.count
                        batch.removeAll(keepingCapacity: true)
                    }
                }
                progress?(result.bytesRead)
                #if DEBUG
                if result.bytesRead - lastLoggedBytes >= 16 * 1_048_576 || done {
                    lastLoggedBytes = result.bytesRead
                    print("[LiveTV] xmltv import \(result.bytesRead / 1_048_576) MB read, "
                          + "\(result.programmesWritten) written, footprint "
                          + String(format: "%.0f", LiveTVDiagnostics.footprintMB()) + " MB")
                }
                #endif
                if done { break }
            }
            if !batch.isEmpty {
                try await store.insertProgrammes(batch, accountID: accountID, generation: generation)
                result.programmesWritten += batch.count
            }
            result.programmesSkipped += parser.skippedProgrammes
            result.channelsMatchedByName = names.matchedChannels
            if Task.isCancelled { throw CancellationError() }
            guard result.programmesWritten > 0 else {
                // Nothing usable (an error page served as 200, or no channel
                // matched): keep the guide we have rather than blank it.
                try? await store.abandonGuideImport(accountID: accountID, generation: generation)
                return result
            }
            try await store.finishGuideImport(accountID: accountID, generation: generation)
            return result
        } catch {
            try? await store.abandonGuideImport(accountID: accountID, generation: generation)
            throw error
        }
    }

    /// XMLTV ids matched to channels by `<display-name>`, shared between the
    /// parser's filter and the import loop (one import, one thread).
    private final class NameMatches {
        var mapped: [String: [String]] = [:]
        var matchedChannels = 0
    }
}
#endif
