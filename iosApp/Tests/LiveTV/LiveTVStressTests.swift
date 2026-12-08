#if os(tvOS)
import XCTest
@testable import Silo

/// §1.4 proof: a full sync of 20,000 channels and a 200 MB XMLTV guide stays
/// under 150 MB of extra memory and finishes in reasonable time.
final class LiveTVStressTests: XCTestCase {
    private var world: LiveTVTestWorld!
    private var guideFile: URL!

    override func setUp() {
        executionTimeAllowance = 300
        world = LiveTVTestWorld()
        guideFile = FileManager.default.temporaryDirectory.appendingPathComponent("stress-\(UUID().uuidString).xml")
    }

    override func tearDown() {
        world.tearDown()
        try? FileManager.default.removeItem(at: guideFile)
    }

    /// Writes ~`targetBytes` of XMLTV for `channels` channels straight to disk.
    private func writeGuide(channels: Int, targetBytes: Int, from: Date) throws -> (bytes: Int, programmes: Int) {
        FileManager.default.createFile(atPath: guideFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: guideFile)
        defer { try? handle.close() }
        var written = 0
        var programmes = 0
        func write(_ s: String) throws {
            let d = Data(s.utf8)
            try handle.write(contentsOf: d)
            written += d.count
        }
        try write(#"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<tv>\n")
        var chunk = ""
        for i in 0..<channels {
            chunk += #"<channel id="ch\#(i).uk"><display-name>Channel \#(i + 1)</display-name><icon src="http://logos.example/\#(i).png"/></channel>"# + "\n"
            if chunk.utf8.count > 1 << 20 { try write(chunk); chunk = "" }
        }
        try write(chunk); chunk = ""
        // Each programme is ~330 bytes; fill slots channel by channel until
        // the target size is reached.
        let description = String(repeating: "A long programme description used to bulk up the guide. ", count: 3)
        var slot = 0
        while written < targetBytes {
            for i in 0..<channels {
                let start = from.addingTimeInterval(TimeInterval(slot * 1800))
                let stop = start.addingTimeInterval(1800)
                chunk += #"<programme start="\#(LiveTVFixtures.xmltvStamp(start))" stop="\#(LiveTVFixtures.xmltvStamp(stop))" channel="ch\#(i).uk"><title lang="en">Programme \#(slot)</title><desc lang="en">\#(description)</desc><category>News</category></programme>"# + "\n"
                programmes += 1
                if chunk.utf8.count > 1 << 20 { try write(chunk); chunk = "" }
            }
            slot += 1
        }
        try write(chunk + "</tv>\n")
        return (written, programmes)
    }

    func testTwoHundredMegabyteGuideAndTwentyThousandChannels() async throws {
        let account = try world.addAccount()
        let channelCount = 20_000
        let from = world.now.addingTimeInterval(-6 * 3600)
        let (bytes, programmes) = try writeGuide(channels: channelCount, targetBytes: 200 * 1024 * 1024, from: from)
        print("[LiveTV] stress guide: \(bytes / 1_048_576) MB, \(programmes) programmes, \(channelCount) channels")

        world.server.set("player_api", .init(body: LiveTVFixtures.accountInfo(now: world.now)))
        world.server.set("get_live_categories", .init(body: LiveTVFixtures.categories(40)))
        world.server.set("get_live_streams", .init(body: LiveTVFixtures.streams(channelCount, categories: 40)))
        // The mock hands back a copy of the guide file as the download.
        world.server.set("xmltv.php", .init(body: try Data(contentsOf: guideFile, options: .alwaysMapped)))

        let sampler = MemorySampler()
        let baseline = MemorySampler.footprint()
        sampler.start()
        let started = Date()
        let outcome = await world.sync.syncIfNeeded(accountID: account.id)
        let seconds = Date().timeIntervalSince(started)
        let peak = sampler.stop()
        XCTAssertEqual(outcome, .synced(channels: true, guide: true))

        let stored = try await world.store.programmeCount(accountID: account.id)
        let channels = try await world.store.channelCount(accountID: account.id)
        let extraMB = Double(peak > baseline ? peak - baseline : 0) / 1_048_576
        print("[LiveTV] stress sync: \(String(format: "%.1f", seconds)) s, peak +\(String(format: "%.1f", extraMB)) MB "
              + "(baseline \(baseline / 1_048_576) MB, peak \(peak / 1_048_576) MB), "
              + "\(channels) channels, \(stored) programmes stored, requests \(world.server.requests.count)")
        XCTAssertEqual(channels, channelCount)
        XCTAssertGreaterThan(stored, 0)
        XCTAssertLessThanOrEqual(world.server.requests.count, 4)
        XCTAssertLessThan(extraMB, 150, "sync used \(extraMB) MB above baseline")

        // The guide query for one screen stays fast on the full store.
        let screen = try await world.store.channels(accountID: account.id, categoryID: "7")
        let queryStart = Date()
        let window = try await world.store.programmes(
            accountID: account.id, channelKeys: screen.prefix(12).map(\.guideKey),
            from: world.now.addingTimeInterval(-3600), to: world.now.addingTimeInterval(4 * 3600)
        )
        let queryMs = Date().timeIntervalSince(queryStart) * 1000
        print("[LiveTV] guide window query (12 channels × 5 h): \(String(format: "%.2f", queryMs)) ms, \(window.count) rows")
        XCTAssertLessThan(queryMs, 100)
    }
}
#endif
