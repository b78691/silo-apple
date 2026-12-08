#if os(tvOS)
import XCTest
@testable import Silo

/// Several provider accounts: each keeps its own cache, syncs take turns
/// (adding a second provider never runs two big imports side by side), the
/// same login can't be added twice, and Recent / the active account behave.
final class LiveTVMultiAccountTests: XCTestCase {
    private var world: LiveTVTestWorld!

    override func setUp() { world = LiveTVTestWorld() }
    override func tearDown() async throws { await world.tearDown() }

    func testTwoAccountsSyncOneAfterAnotherIntoSeparateCaches() async throws {
        let first = try world.addAccount(username: "first", name: "First")
        let second = try world.addAccount(username: "second", name: "Second")
        world.serveProvider(channels: 6)

        async let a = world.sync.syncIfNeeded(accountID: first.id)
        async let b = world.sync.syncIfNeeded(accountID: second.id)
        let outcomes = await [a, b]
        XCTAssertEqual(outcomes, [.synced(channels: true, guide: true), .synced(channels: true, guide: true)])

        // One sync ran to the end before the other began: never interleaved.
        let oneSync = ["player_api", "get_live_categories", "get_live_streams", "xmltv.php"]
        XCTAssertEqual(world.server.routesHit, oneSync + oneSync)

        for account in [first, second] {
            let channels = try await world.store.channelCount(accountID: account.id)
            XCTAssertEqual(channels, 6)
            let hasGuide = try await world.store.hasGuide(accountID: account.id)
            XCTAssertTrue(hasGuide)
        }
    }

    func testRemovingOneAccountKeepsTheOther() async throws {
        let first = try world.addAccount(username: "first", name: "First")
        let second = try world.addAccount(username: "second", name: "Second")
        world.serveProvider(channels: 4)
        await world.sync.syncIfNeeded(accountID: first.id)
        await world.sync.syncIfNeeded(accountID: second.id)

        world.accounts.remove(first.id)
        try await world.store.removeAccount(first.id)

        let gone = try await world.store.channelCount(accountID: first.id)
        XCTAssertEqual(gone, 0)
        let kept = try await world.store.channelCount(accountID: second.id)
        XCTAssertEqual(kept, 4)
        let keptGuide = try await world.store.hasGuide(accountID: second.id)
        XCTAssertTrue(keptGuide)
        XCTAssertEqual(world.accounts.activeAccount?.id, second.id)
    }

    func testTheSameLoginIsFoundBeforeItIsAddedTwice() throws {
        let account = try world.addAccount()
        let same = try XCTUnwrap(XtreamCredentials(server: "line.provider.tv:8080/", username: "silo_user", password: "other"))
        XCTAssertEqual(world.accounts.existingAccount(for: same)?.id, account.id)
        // Editing that account may keep its own login.
        XCTAssertNil(world.accounts.existingAccount(for: same, excluding: account.id))
        let other = try XCTUnwrap(XtreamCredentials(server: "http://line.provider.tv:8080", username: "someone",
                                                    password: "x"))
        XCTAssertNil(world.accounts.existingAccount(for: other))
    }

    func testRecentIsNewestFirstWithoutRepeatsAndCapped() {
        let id = "a"
        for streamID in 1...25 { world.accounts.noteWatched(streamID, accountID: id) }
        world.accounts.noteWatched(10, accountID: id)
        let recent = world.accounts.recentChannels(id)
        XCTAssertEqual(recent.count, LiveTVAccountStore.recentCapacity)
        XCTAssertEqual(Array(recent.prefix(3)), [10, 25, 24])
        XCTAssertEqual(Set(recent).count, recent.count)
    }

    func testTheActiveAccountFallsBackToTheFirst() throws {
        let first = try world.addAccount(username: "first", name: "First")
        let second = try world.addAccount(username: "second", name: "Second")
        XCTAssertEqual(world.accounts.activeAccount?.id, first.id)
        world.accounts.setActiveAccount(second.id)
        XCTAssertEqual(world.accounts.activeAccount?.id, second.id)
        world.accounts.remove(second.id)
        XCTAssertEqual(world.accounts.activeAccount?.id, first.id)
    }

    func testLastGroupIsRememberedPerAccount() {
        world.accounts.setLastCategory("7", accountID: "a")
        world.accounts.setLastCategory("12", accountID: "b")
        XCTAssertEqual(world.accounts.lastCategory("a"), "7")
        XCTAssertEqual(world.accounts.lastCategory("b"), "12")
    }
}
#endif
