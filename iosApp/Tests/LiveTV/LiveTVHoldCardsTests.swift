#if os(tvOS)
import XCTest
@testable import Silo

/// The hold cards' choices: channel numbers, channel order, Recent, the
/// default account, saved Multiview sets, a league's channel, and that every
/// one of them is in the backups.
final class LiveTVHoldCardsTests: XCTestCase {
    private var suite = ""

    override func tearDown() {
        if !suite.isEmpty { UserDefaults().removePersistentDomain(forName: suite) }
    }

    private func makeSettings() -> LiveTVSettings {
        suite = "org.silo.livetv.test.\(UUID().uuidString)"
        return LiveTVSettings(defaults: UserDefaults(suiteName: suite)!)
    }

    private func makeStore(_ settings: LiveTVSettings) -> LiveTVAccountStore {
        LiveTVAccountStore(settings: settings, keychain: LiveTVKeychain(service: "org.silo.livetv.xtream.test.\(UUID().uuidString)"))
    }

    // MARK: Channel numbers

    func testANumberInUseSwaps() {
        let store = makeStore(makeSettings())
        let provider = [1: 401, 2: 402, 3: 403]
        store.assignChannelNumber(401, streamID: 2, providerNumbers: provider, accountID: "acc")
        XCTAssertEqual(store.channelNumbers("acc"), [2: 401, 1: 402], "the channel that had 401 takes 402")

        // Back to the provider's number: the two swap back, nothing stored.
        store.assignChannelNumber(nil, streamID: 2, providerNumbers: provider, accountID: "acc")
        XCTAssertEqual(store.channelNumbers("acc"), [:])
    }

    func testAFreeNumberIsJustTaken() {
        let store = makeStore(makeSettings())
        store.assignChannelNumber(7, streamID: 3, providerNumbers: [1: 401, 3: 403], accountID: "acc")
        XCTAssertEqual(store.channelNumbers("acc"), [3: 7])
    }

    // MARK: Order, Recent, start category, default account

    func testChannelOrderPerCategory() {
        let store = makeStore(makeSettings())
        store.setChannelOrder([5, 2, 9], categoryID: "12", accountID: "acc")
        XCTAssertEqual(store.channelOrder("acc", categoryID: "12"), [5, 2, 9])
        XCTAssertEqual(store.channelOrder("acc", categoryID: "13"), [], "each category keeps its own")
        store.setChannelOrder([], categoryID: "12", accountID: "acc")
        XCTAssertEqual(store.channelOrder("acc", categoryID: "12"), [], "reset to the provider's order")
    }

    func testRecentCanBeTrimmedOrCleared() {
        let store = makeStore(makeSettings())
        for id in [1, 2, 3] { store.noteWatched(id, accountID: "acc") }
        store.removeRecent(2, accountID: "acc")
        XCTAssertEqual(store.recentChannels("acc"), [3, 1])
        store.clearRecent("acc")
        XCTAssertEqual(store.recentChannels("acc"), [])
    }

    func testDefaultAccountOpensUntilAnotherIsPicked() throws {
        let settings = makeSettings()
        let store = makeStore(settings)
        let first = try store.add(name: "Home", credentials: XCTUnwrap(XtreamCredentials(server: "http://a.test", username: "u", password: "p")))
        let second = try store.add(name: "Backup", credentials: XCTUnwrap(XtreamCredentials(server: "http://b.test", username: "u", password: "p")))
        settings.defaults.set(first.id, forKey: "livetv.activeAccount")
        store.defaultAccountID = second.id
        XCTAssertEqual(makeStore(settings).activeAccount?.id, second.id, "a new run opens on the default")
        store.setActiveAccount(first.id)
        XCTAssertEqual(store.activeAccount?.id, first.id, "picking another this run wins")
    }

    // MARK: Reorder controls

    func testReorderMovesAndFocus() {
        typealias C = LiveTVReorderControls<String>
        let fields = (top: "top", bottom: "bottom", up: "up", down: "down", done: "done")
        XCTAssertEqual(C.moved(["a", "b", "c", "d"], from: 2, .top), ["c", "a", "b", "d"])
        XCTAssertEqual(C.moved(["a", "b", "c", "d"], from: 0, .bottom), ["b", "c", "d", "a"])
        XCTAssertEqual(C.moved(["a", "b", "c"], from: 0, .up), ["a", "b", "c"])
        XCTAssertEqual(C.focusAfter(.top, position: 1, total: 6, fields: fields), "down",
                       "after Send to Top, Down One is next")
        XCTAssertEqual(C.focusAfter(.down, position: 6, total: 6, fields: fields), "up")
        XCTAssertNil(C.focusAfter(.down, position: 3, total: 6, fields: fields))
    }

    // MARK: Multiview

    func testASavedSetKeepsItsPlaces() throws {
        let settings = makeSettings()
        let set = LiveTVMultiviewSet(id: "s", name: "Saturday football",
                                     channels: [.init(accountID: "a", streamID: 1), .init(accountID: "a", streamID: 2)],
                                     layout: "focus", mainIndex: 1, soundIndex: 0)
        settings.multiviewSets = [set]
        XCTAssertEqual(settings.multiviewSets, [set])
    }

    @MainActor
    func testMovingAPictureFindsItsNeighbour() {
        let a = UUID(), b = UUID(), c = UUID()
        let frames: [LiveTVMultiviewView.Slot: CGRect] = [
            .tile(a): CGRect(x: 0, y: 0, width: 900, height: 500),
            .tile(b): CGRect(x: 960, y: 0, width: 900, height: 500),
            .tile(c): CGRect(x: 0, y: 540, width: 900, height: 500),
        ]
        XCTAssertEqual(LiveTVMultiviewView.neighbour(of: a, .right, frames: frames, tiles: [a, b, c]), b)
        XCTAssertEqual(LiveTVMultiviewView.neighbour(of: a, .down, frames: frames, tiles: [a, b, c]), c)
        XCTAssertNil(LiveTVMultiviewView.neighbour(of: a, .left, frames: frames, tiles: [a, b, c]))
    }

    // MARK: Backups

    func testEveryChoiceIsInTheBackups() {
        let settings = makeSettings()
        let store = makeStore(settings)
        store.setChannelOrder([3, 1], categoryID: "12", accountID: "acc")
        store.assignChannelNumber(7, streamID: 3, providerNumbers: [3: 403], accountID: "acc")
        store.setStartCategory("12", accountID: "acc")
        store.defaultAccountID = "acc"
        store.setCategoryName("Sport", categoryID: "12", accountID: "acc")
        settings.sportsLeagueChannels = ["premierLeague": "UK|acc|sky sports main event"]
        settings.multiviewSets = [LiveTVMultiviewSet(id: "s", name: "Set", channels: [], layout: "grid",
                                                     mainIndex: nil, soundIndex: nil)]
        let copied = Set(LiveTVBackup.liveTVValues(in: settings.defaults).keys)
        for key in ["livetv.channelOrders.acc", "livetv.channelNumbers.acc", "livetv.startCategory.acc", "livetv.defaultAccount",
                    "livetv.categoryNames.acc", "livetv.sportsLeagueChannels", "livetv.multiviewSets"] {
            XCTAssertTrue(copied.contains(key), "\(key) is in the Keychain copy and the iPhone backup")
        }
    }
}
#endif
