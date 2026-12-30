#if os(tvOS)
import XCTest
@testable import Silo

/// Backup channels: which channels are versions of one another, and which
/// the player offers or switches to after a failure.
final class IPTVChannelVersionsTests: XCTestCase {
    private typealias Candidate = IPTVChannelVersions.Candidate

    private func channel(_ id: Int, _ name: String, epg: String? = nil, account: String = "a", category: String? = nil) -> IPTVChannel {
        IPTVChannel(accountID: account, streamID: id, number: id, name: name, iconURL: nil, epgChannelID: epg,
                    categoryID: category, hasArchive: false, archiveDays: 0, isAdult: false)
    }

    private func candidate(_ id: Int, _ name: String, epg: String? = nil, account: String = "a", group: String? = nil) -> Candidate {
        Candidate(channel: channel(id, name, epg: epg, account: account, category: group), providerChannelName: name, group: group,
                  accountName: "Provider \(account)")
    }

    private func names(_ versions: [IPTVChannelVersion]) -> [String] { versions.map(\.channel.name) }

    // MARK: Names

    func testNamesAreReadTheWayProvidersWriteThem() {
        let plain = IPTVChannelVersions.parse("UK: BBC One HD")
        XCTAssertEqual(plain.region, "UK")
        XCTAssertEqual(plain.words, ["BBC", "1"])
        XCTAssertEqual(plain.quality, .hd)
        for name in ["UK| BBC ONE FHD", "[UK] BBC 1 1080p", "|UK| BBC One FHD (Backup)", "UK ▎BBC ONE ᶠᴴᴰ", "GB: BBC One FHD HEVC 50fps",
                     "UHD| UK| BBC One FHD"] {
            let read = IPTVChannelVersions.parse(name)
            XCTAssertEqual(read.region, "UK", name)
            XCTAssertEqual(read.words, ["BBC", "1"], name)
        }
        XCTAssertEqual(IPTVChannelVersions.parse("Sky Sports F1 ⁴ᴷ").quality, .uhd)
        XCTAssertNil(IPTVChannelVersions.parse("Sky Sports F1").quality)
        XCTAssertEqual(IPTVChannelVersions.parse("BBC One", group: "UK | Entertainment").region, "UK")
    }

    // MARK: Matching

    func testOtherQualitiesAreFoundBestFirst() {
        let playing = channel(1, "UK: Sky Sports F1 4K")
        let found = IPTVChannelVersions.find(for: playing, among: [
            candidate(1, "UK: Sky Sports F1 4K"), candidate(2, "UK: Sky Sports F1 SD"), candidate(3, "UK: Sky Sports F1"),
            candidate(4, "UK: Sky Sports F1 FHD"), candidate(5, "UK: Sky Sports F1 HD"),
        ])
        XCTAssertEqual(found.map(\.channel.streamID), [4, 5, 3, 2])
        XCTAssertTrue(found.allSatisfy(\.isExact))
    }

    func testDifferentChannelsAreNotVersions() {
        let others = [candidate(2, "UK: Sky Sports 2 HD"), candidate(3, "UK: Channel 4 +1 HD"), candidate(4, "DE: Sky Sports 1 HD"),
                      candidate(5, "UK: Sky Sports HD")]
        XCTAssertEqual(names(IPTVChannelVersions.find(for: channel(1, "UK: Sky Sports 1 FHD"), among: others)), [])
        XCTAssertEqual(names(IPTVChannelVersions.find(for: channel(1, "UK: Channel 4 FHD"), among: others)), [])
        // Even on one guide: a +1 channel, or the next number along.
        let shared = [candidate(3, "UK: Channel 4 +1 HD", epg: "c4"), candidate(5, "UK: Channel 4 7 HD", epg: "c4")]
        XCTAssertEqual(names(IPTVChannelVersions.find(for: channel(1, "UK: Channel 4 FHD", epg: "c4"), among: shared)), [])
    }

    func testARegionalChannelOnTheSameGuideIsOfferedButNotExact() {
        let found = IPTVChannelVersions.find(for: channel(1, "UK: BBC One HD", epg: "bbc1.uk"), among: [
            candidate(2, "UK: BBC One Scotland HD", epg: "BBC1.uk"), candidate(3, "UK: BBC One SD", epg: "bbc1.uk"),
        ])
        XCTAssertEqual(found.map(\.channel.streamID), [3, 2])
        XCTAssertEqual(found.map(\.isExact), [true, false])
    }

    func testANameWithoutACountryNeedsTheSameGuide() {
        let playing = channel(1, "UK: Eurosport 1 HD", epg: "euro1")
        XCTAssertTrue(IPTVChannelVersions.find(for: playing, among: [candidate(2, "Eurosport 1 FHD")]).isEmpty)
        XCTAssertEqual(IPTVChannelVersions.find(for: playing, among: [candidate(2, "Eurosport 1 FHD", epg: "euro1")]).count, 1)
    }

    func testAPlaceholderGuideIDMatchesNothing() {
        let crowd = (2...30).map { candidate($0, $0 == 2 ? "Event Extra" : "Something \($0)", epg: "none") }
        XCTAssertTrue(IPTVChannelVersions.find(for: channel(1, "Event", epg: "none"), among: crowd).isEmpty)
    }

    func testAnotherProvidersCopyComesAfterTheChannelsOwn() {
        let found = IPTVChannelVersions.find(for: channel(1, "UK: TNT Sports 1 FHD"), among: [
            candidate(1, "UK: TNT Sports 1 FHD", group: "UK Sports"), candidate(2, "UK: TNT Sports 1 SD", group: "UK Sports"),
            candidate(1, "UK| TNT Sports 1 4K", account: "b", group: "Uk Sports "),
        ])
        XCTAssertEqual(found.map(\.providerName), [nil, "Provider b"], "the same stream id on another account is another channel")
    }

    func testBackupsComeOnlyFromTheChannelsOwnCategory() {
        let playing = channel(1, "UK: Sky Sports F1 4K", epg: "f1", category: "UK Sports")
        let found = IPTVChannelVersions.find(for: playing, among: [
            candidate(1, "UK: Sky Sports F1 4K", epg: "f1", group: "UK Sports"),
            candidate(2, "UK: Sky Sports F1 FHD", epg: "f1", group: "UK Events"),
            candidate(3, "UK: Sky Sports F1 HD", epg: "f1", group: "UK Sports"),
            candidate(4, "UK: Sky Sports F1 SD", epg: "f1"),
            candidate(5, "UK: Sky Sports F1 FHD", epg: "f1", account: "b", group: "UK Events"),
            candidate(6, "UK: Sky Sports F1 FHD", epg: "f1", account: "b"),
        ])
        XCTAssertEqual(found.map(\.channel.streamID), [3])
    }

    // MARK: After a failure

    func testSwitchingByItselfIsOffUntilTurnedOn() async throws {
        let world = LiveTVTestWorld()
        XCTAssertFalse(world.settings.autoBackup)
        world.settings.autoBackup = true
        XCTAssertTrue(world.settings.autoBackup)
        await world.tearDown()
    }

    func testTheCategorysChannelsAreOfferedUnlessTheAccountIsTheProblem() {
        XCTAssertTrue(IPTVBackupRules.offersCategory(after: .noData))
        XCTAssertTrue(IPTVBackupRules.offersCategory(after: .notFound))
        XCTAssertFalse(IPTVBackupRules.offersCategory(after: .accountExpired))
        XCTAssertFalse(IPTVBackupRules.offersCategory(after: .connectionLimit(max: 1)))
    }

    private var versions: [IPTVChannelVersion] {
        IPTVChannelVersions.find(for: channel(1, "UK: ITV1 4K"), among: [
            candidate(1, "UK: ITV1 4K", group: "UK"), candidate(2, "UK: ITV1 FHD", group: "UK"),
            candidate(3, "UK: ITV1 HD", group: "UK"), candidate(4, "UK: ITV1 HD Backup", group: "UK"),
            candidate(5, "UK: ITV1 FHD", account: "b", group: "UK"),
        ])
    }

    func testOnlyAnotherProviderHelpsWhenTheAccountIsTheProblem() {
        XCTAssertEqual(IPTVBackupRules.offered(versions, after: .notFound).count, 4)
        for kind in [LivePlaybackProblem.Kind.unreachable, .accountExpired, .connectionLimit(max: 1), .loginRejected] {
            XCTAssertEqual(IPTVBackupRules.offered(versions, after: kind).map(\.channel.streamID), [5], "\(kind)")
        }
    }

    func testThePlayerSwitchesByItselfOnlyForAStreamAtFaultAndOnlyTwice() {
        XCTAssertEqual(IPTVBackupRules.automatic(versions, after: .noData, failures: 1)?.channel.streamID, 2)
        XCTAssertNotNil(IPTVBackupRules.automatic(versions, after: .noData, failures: 2))
        XCTAssertNil(IPTVBackupRules.automatic(versions, after: .noData, failures: 3))
        XCTAssertNil(IPTVBackupRules.automatic(versions, after: .refused(status: 403), failures: 1))
        XCTAssertNil(IPTVBackupRules.automatic(versions, after: .unreachable, failures: 1))
        let relatives = versions.map { version -> IPTVChannelVersion in
            var version = version
            version.isExact = false
            return version
        }
        XCTAssertNil(IPTVBackupRules.automatic(relatives, after: .noData, failures: 1), "never to a different channel")
    }

    func testTheButtonsNeverReadTheSame() {
        XCTAssertEqual(IPTVBackupRules.buttons(versions, playing: .uhd).map(\.channel.streamID), [2, 3])
        XCTAssertEqual(IPTVBackupRules.buttons(Array(versions.dropFirst()), playing: .uhd).map(\.channel.streamID), [3, 5])
    }

    func testUpAndDownGoOnFromTheFailedChannelsPlace() {
        let lineup = [channel(10, "A"), channel(1, "ITV1 4K"), channel(11, "B")]
        XCTAssertEqual(IPTVBackupRules.lineup(lineup, replacing: lineup[1], with: channel(2, "ITV1 HD")).map(\.streamID), [10, 2, 11])
        XCTAssertEqual(IPTVBackupRules.lineup(lineup, replacing: lineup[1], with: lineup[2]).map(\.streamID), [10, 1, 11])
        XCTAssertEqual(IPTVBackupRules.lineup([], replacing: lineup[1], with: lineup[2]), [])
    }

    // MARK: From the cache

    func testTheCategoryHoldsItsOwnChannelsAndIsNotOfferedWhenLockedOrAlone() async throws {
        let world = LiveTVTestWorld()
        let account = try world.addAccount()
        try await world.store.replaceLineup(
            accountID: account.id, categories: [XtreamCategory(id: "1", name: "UK Sports"), XtreamCategory(id: "2", name: "UK News")],
            streams: [XtreamLiveStream(streamID: 1, number: 1, name: "Sky Sports F1", categoryID: "1"),
                      XtreamLiveStream(streamID: 2, number: 2, name: "TNT Sports 1", categoryID: "1"),
                      XtreamLiveStream(streamID: 3, number: 3, name: "Sky News", categoryID: "2")]
        )
        let source = LiveTVStoreGuideSource(accountID: account.id, store: world.store, accounts: world.accounts, settings: world.settings)
        let all = try await world.store.allChannels(accountID: account.id)
        let sport = try XCTUnwrap(all.first { $0.streamID == 1 }), news = try XCTUnwrap(all.first { $0.streamID == 3 })
        let category = await IPTVCategoryChannels.load(for: sport, from: source)
        XCTAssertEqual(category?.name, "UK Sports")
        XCTAssertEqual(category?.channels.map(\.streamID), [1, 2])
        let alone = await IPTVCategoryChannels.load(for: news, from: source)
        XCTAssertNil(alone)
        world.accounts.setLockedCategories(["1"], accountID: account.id)
        let locked = await IPTVCategoryChannels.load(for: sport, from: source)
        XCTAssertNil(locked)
        await world.tearDown()
    }

    func testCandidatesKeepTheProvidersNamesAndLeaveOutLockedAndHiddenChannels() async throws {
        let world = LiveTVTestWorld()
        let account = try world.addAccount()
        try await world.store.replaceLineup(
            accountID: account.id, categories: [XtreamCategory(id: "1", name: "UK | Sports"), XtreamCategory(id: "2", name: "Adult")],
            streams: [XtreamLiveStream(streamID: 1, number: 1, name: "Sky Sports F1 4K", categoryID: "1"),
                      XtreamLiveStream(streamID: 2, number: 2, name: "Sky Sports F1 HD", categoryID: "1"),
                      XtreamLiveStream(streamID: 3, number: 3, name: "Sky Sports F1 SD", categoryID: "1"),
                      XtreamLiveStream(streamID: 4, number: 4, name: "Sky Sports F1 FHD", categoryID: "2")]
        )
        world.settings.lockAdultGroups = true
        world.accounts.setChannelHidden(3, true, accountID: account.id)
        world.accounts.setChannelName("Formula 1", streamID: 1, accountID: account.id)
        let source = LiveTVStoreGuideSource(accountID: account.id, store: world.store, accounts: world.accounts, settings: world.settings)
        let candidates = await source.versionCandidates(accountName: "Home")
        XCTAssertEqual(candidates.map(\.channel.streamID), [1, 2])
        XCTAssertEqual(candidates.first?.channel.name, "Formula 1")
        let playing = try XCTUnwrap(candidates.first?.channel)
        XCTAssertEqual(IPTVChannelVersions.find(for: playing, among: candidates).map(\.channel.streamID), [2],
                       "a renamed channel is still recognised")
        await world.tearDown()
    }
}
#endif
