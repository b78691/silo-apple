#if os(tvOS)
import XCTest
@testable import Silo

/// The Keychain copy of Live TV's choices: written on change, restored into
/// a fresh install only.
final class LiveTVBackupTests: XCTestCase {
    private var suites: [String] = []
    private var backups: [LiveTVBackup] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        backups.forEach { $0.removeCopy() }
        suites = []
        backups = []
    }

    private func makeDefaults() -> UserDefaults {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func makeBackup(service: String) -> LiveTVBackup {
        let backup = LiveTVBackup(service: service)
        backups.append(backup)
        return backup
    }

    func testAFreshInstallGetsEverythingBack() throws {
        let service = "org.silo.livetv.backup.test.\(UUID().uuidString)"
        let installed = makeDefaults()
        installed.set([101, 7, 42], forKey: "livetv.favourites.acc")
        installed.set(["12", "40"], forKey: "livetv.hiddenCategories.acc")
        installed.set(Data([1, 2, 3]), forKey: "livetv.accounts")
        installed.set(true, forKey: "livetv.livePreview")
        installed.set("not ours", forKey: "silo.somethingElse")
        let first = makeBackup(service: service)
        first.attach(installed)
        XCTAssertNotNil(first.savedAt)

        // Delete and reinstall: an empty suite, the same Keychain.
        let fresh = makeDefaults()
        let second = makeBackup(service: service)
        XCTAssertEqual(second.restoreIfEmpty(fresh), 4)
        XCTAssertEqual(fresh.array(forKey: "livetv.favourites.acc") as? [Int], [101, 7, 42], "favourites keep their order")
        XCTAssertEqual(fresh.stringArray(forKey: "livetv.hiddenCategories.acc"), ["12", "40"])
        XCTAssertEqual(fresh.data(forKey: "livetv.accounts"), Data([1, 2, 3]))
        XCTAssertEqual(fresh.object(forKey: "livetv.livePreview") as? Bool, true)
        XCTAssertNil(fresh.object(forKey: "silo.somethingElse"), "only Live TV's keys are copied")
        XCTAssertNotNil(second.restoredAt)
    }

    func testAnInstallWithItsOwnChoicesIsNeverOverwritten() {
        let service = "org.silo.livetv.backup.test.\(UUID().uuidString)"
        let old = makeDefaults()
        old.set([1], forKey: "livetv.favourites.acc")
        makeBackup(service: service).attach(old)

        let current = makeDefaults()
        current.set([2], forKey: "livetv.favourites.acc")
        XCTAssertEqual(makeBackup(service: service).restoreIfEmpty(current), 0)
        XCTAssertEqual(current.array(forKey: "livetv.favourites.acc") as? [Int], [2])
    }

    func testChangesReachTheCopy() {
        let service = "org.silo.livetv.backup.test.\(UUID().uuidString)"
        let defaults = makeDefaults()
        let backup = makeBackup(service: service)
        backup.attach(defaults)
        defaults.set([9], forKey: "livetv.favourites.acc")
        backup.saveNow()
        let copy = backup.read().flatMap(LiveTVBackup.decode)
        XCTAssertEqual(copy?.values["livetv.favourites.acc"] as? [Int], [9])
        XCTAssertNotNil(copy?.savedAt)
    }

    func testNothingToRestoreLeavesTheInstallEmpty() {
        let fresh = makeDefaults()
        let backup = makeBackup(service: "org.silo.livetv.backup.test.\(UUID().uuidString)")
        XCTAssertEqual(backup.restoreIfEmpty(fresh), 0)
        XCTAssertNil(backup.restoredAt)
        XCTAssertTrue(LiveTVBackup.liveTVValues(in: fresh).isEmpty)
    }
}
#endif
