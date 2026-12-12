#if os(tvOS)
import XCTest
@testable import Silo

/// Renaming categories from the guide's hold menu, and its position text.
final class LiveTVCategoryEditTests: XCTestCase {
    private var suite = ""

    override func tearDown() {
        if !suite.isEmpty { UserDefaults().removePersistentDomain(forName: suite) }
    }

    private func makeStore() -> LiveTVAccountStore {
        suite = "org.silo.livetv.test.\(UUID().uuidString)"
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: suite)!)
        return LiveTVAccountStore(settings: settings, keychain: LiveTVKeychain(service: "org.silo.livetv.xtream.test.\(UUID().uuidString)"))
    }

    func testARenameShowsAndCanBeUndone() {
        let store = makeStore()
        let category = LiveTVCategory(accountID: "acc", id: "12", name: "UK | Sky Sports", sortIndex: 0, channelCount: 22)
        XCTAssertEqual(store.displayName(of: category), "UK | Sky Sports")
        store.setCategoryName("  Sky Sports  ", categoryID: "12", accountID: "acc")
        XCTAssertEqual(store.displayName(of: category), "Sky Sports")
        store.setCategoryName("", categoryID: "12", accountID: "acc")
        XCTAssertEqual(store.displayName(of: category), "UK | Sky Sports", "an empty name goes back to the provider's")
    }

    func testYourGroupsRenameButNeverToNothing() {
        let store = makeStore()
        let group = store.addCustomGroup(named: "Footy", accountID: "acc")
        store.renameCustomGroup(group.id, to: "Football", accountID: "acc")
        XCTAssertEqual(store.customGroups("acc").first?.name, "Football")
        store.renameCustomGroup(group.id, to: "   ", accountID: "acc")
        XCTAssertEqual(store.customGroups("acc").first?.name, "Football")
    }

    func testOrdinals() {
        let english = Locale(identifier: "en_GB")
        guard Locale.current.language.languageCode == english.language.languageCode else { return }
        XCTAssertEqual(LiveTVCategoryEditor.ordinal(1), "1st")
        XCTAssertEqual(LiveTVCategoryEditor.ordinal(3), "3rd")
        XCTAssertEqual(LiveTVCategoryEditor.ordinal(11), "11th")
        XCTAssertEqual(LiveTVCategoryEditor.ordinal(22), "22nd")
    }
}
#endif
