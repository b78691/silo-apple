#if os(tvOS)
import XCTest
@testable import Silo

final class LiveTVCategoryOrderTests: XCTestCase {
    func testCustomOrderWinsAndNewGroupsKeepProviderOrderAfter() {
        let provider = ["a", "b", "c", "d", "e"]
        let ordered = LiveTVAccountStore.applyOrder(["d", "b", "gone"], to: provider, id: { $0 })
        XCTAssertEqual(ordered, ["d", "b", "a", "c", "e"])
    }

    func testEmptyOrderIsTheProviderOrder() {
        XCTAssertEqual(LiveTVAccountStore.applyOrder([], to: ["x", "y"], id: { $0 }), ["x", "y"])
    }

    func testOrderIsSavedPerAccount() {
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: "order.\(UUID().uuidString)")!)
        let store = LiveTVAccountStore(settings: settings, keychain: LiveTVKeychain(service: "order.\(UUID().uuidString)"))
        store.setCategoryOrder(["3", "1"], accountID: "a")
        XCTAssertEqual(store.categoryOrder("a"), ["3", "1"])
        XCTAssertEqual(store.categoryOrder("b"), [])
        store.setCategoryOrder([], accountID: "a")
        XCTAssertEqual(store.categoryOrder("a"), [])
    }
}
#endif
