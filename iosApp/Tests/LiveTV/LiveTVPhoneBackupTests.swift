#if os(tvOS)
import XCTest
@testable import Silo

/// Back up to iPhone / Restore from iPhone: the encrypted file, putting it
/// back, and the local link the phone talks to.
final class LiveTVPhoneBackupTests: XCTestCase {
    private var suites: [String] = []
    private var keychains: [LiveTVKeychain] = []
    /// Few rounds, so the tests stay quick (the app uses 600,000).
    private let rounds: UInt32 = 1_000

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        keychains.forEach { $0.removeAll() }
        suites = []
        keychains = []
    }

    private func makeDefaults() -> UserDefaults {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func makeKeychain() -> LiveTVKeychain {
        let keychain = LiveTVKeychain(service: "org.silo.livetv.xtream.test.\(UUID().uuidString)")
        keychains.append(keychain)
        return keychain
    }

    private func sampleSetup() throws -> (UserDefaults, LiveTVKeychain) {
        let defaults = makeDefaults()
        let account = LiveTVAccount(id: "acc", name: "Home Provider", server: "http://example.test:8080",
                                    username: "demo", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        defaults.set(try JSONEncoder().encode([account]), forKey: "livetv.accounts")
        defaults.set([101, 7, 42], forKey: "livetv.favourites.acc")
        defaults.set([5, 6], forKey: "livetv.recentChannels.acc")
        defaults.set(true, forKey: "livetv.livePreview")
        defaults.set("not ours", forKey: "silo.somethingElse")
        let keychain = makeKeychain()
        try keychain.setPassword("demo-password", for: "acc")
        try keychain.setParentalPIN("1234")
        return (defaults, keychain)
    }

    // MARK: The file

    func testABackupOpensWithItsPasswordAndHoldsEverything() throws {
        let (defaults, keychain) = try sampleSetup()
        let contents = LiveTVBackupFile.collect(defaults: defaults, keychain: keychain)
        let file = try LiveTVBackupFile.encrypt(contents, password: "correct horse", rounds: rounds)
        XCTAssertTrue(LiveTVBackupFile.looksLikeBackup(file))

        let opened = try LiveTVBackupFile.decrypt(file, password: "correct horse")
        XCTAssertEqual(opened.values["livetv.favourites.acc"] as? [Int], [101, 7, 42])
        XCTAssertEqual(opened.values["livetv.recentChannels.acc"] as? [Int], [5, 6])
        XCTAssertNil(opened.values["silo.somethingElse"], "only Live TV's keys go in the backup")
        XCTAssertEqual(opened.secrets["acc"], "demo-password")
        XCTAssertEqual(opened.secrets[LiveTVKeychain.parentalPINAccount], "1234")
        XCTAssertEqual(opened.accounts.map(\.name), ["Home Provider"])
        XCTAssertEqual(opened.favouriteCount, 3)
    }

    func testNothingReadableWithoutThePassword() throws {
        let (defaults, keychain) = try sampleSetup()
        let file = try LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(defaults: defaults, keychain: keychain),
                                                password: "correct horse", rounds: rounds)
        XCTAssertThrowsError(try LiveTVBackupFile.decrypt(file, password: "wrong horse")) {
            XCTAssertEqual($0 as? LiveTVBackupFile.Failure, .wrongPassword)
        }
        // Neither the password nor any setting is in the file in the clear.
        for secret in ["demo-password", "example.test", "Home Provider", "livetv.favourites"] {
            XCTAssertNil(file.range(of: Data(secret.utf8)), "\(secret) is readable in the file")
        }
    }

    func testTwoBackupsWithTheSamePasswordDiffer() throws {
        let (defaults, keychain) = try sampleSetup()
        let contents = LiveTVBackupFile.collect(defaults: defaults, keychain: keychain)
        let a = try LiveTVBackupFile.encrypt(contents, password: "correct horse", rounds: rounds)
        let b = try LiveTVBackupFile.encrypt(contents, password: "correct horse", rounds: rounds)
        XCTAssertNotEqual(a, b, "each backup has its own salt and nonce")
    }

    func testAChangedFileDoesNotOpen() throws {
        let (defaults, keychain) = try sampleSetup()
        var file = try LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(defaults: defaults, keychain: keychain),
                                                password: "correct horse", rounds: rounds)
        file[file.count - 20] ^= 0x01
        XCTAssertThrowsError(try LiveTVBackupFile.decrypt(file, password: "correct horse"))

        // Changing the rounds in the header is caught too (it's authenticated).
        var weaker = try LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(defaults: defaults, keychain: keychain),
                                                  password: "correct horse", rounds: 2_000)
        weaker[LiveTVBackupFile.magic.count + 4] = 0xE8 // 2000 (0x07D0) → 2024 (0x07E8), still allowed
        XCTAssertThrowsError(try LiveTVBackupFile.decrypt(weaker, password: "correct horse"))
    }

    func testOtherFilesAreNotBackups() {
        XCTAssertFalse(LiveTVBackupFile.looksLikeBackup(Data("hello".utf8)))
        XCTAssertThrowsError(try LiveTVBackupFile.decrypt(Data(repeating: 7, count: 200), password: "x")) {
            XCTAssertEqual($0 as? LiveTVBackupFile.Failure, .notABackup)
        }
    }

    // MARK: Restore

    func testRestoreReplacesEverythingLiveTVKeeps() throws {
        let (defaults, keychain) = try sampleSetup()
        let file = try LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(defaults: defaults, keychain: keychain),
                                                password: "correct horse", rounds: rounds)

        // Another install (say, signed with a new certificate) with its own setup.
        let target = makeDefaults()
        target.set([999], forKey: "livetv.favourites.other")
        target.set("keep me", forKey: "silo.somethingElse")
        let targetKeychain = makeKeychain()
        try targetKeychain.setPassword("other-password", for: "other")

        try LiveTVBackupFile.apply(LiveTVBackupFile.decrypt(file, password: "correct horse"),
                                   to: target, keychain: targetKeychain)
        XCTAssertEqual(target.array(forKey: "livetv.favourites.acc") as? [Int], [101, 7, 42])
        XCTAssertNil(target.object(forKey: "livetv.favourites.other"), "the old setup is replaced, not merged")
        XCTAssertEqual(target.string(forKey: "silo.somethingElse"), "keep me", "Silo's own keys are never touched")
        XCTAssertEqual(targetKeychain.password(for: "acc"), "demo-password")
        XCTAssertEqual(targetKeychain.parentalPIN, "1234")
        XCTAssertNil(targetKeychain.password(for: "other"))

        let store = LiveTVAccountStore(settings: LiveTVSettings(defaults: target), keychain: targetKeychain)
        XCTAssertEqual(store.accounts.map(\.id), ["acc"])
        XCTAssertNotNil(store.accounts.first.flatMap(store.credentials(for:)), "the account can log in at once")
    }

    // MARK: The link

    func testRequestHeadParsing() {
        let head = LiveTVHTTPHead(Data("POST /abc HTTP/1.1\r\nHost: tv\r\ncontent-length: 42".utf8))
        XCTAssertEqual(head, LiveTVHTTPHead(Data("POST /abc HTTP/1.1\r\nContent-Length:42".utf8)))
        XCTAssertEqual(head?.method, "POST")
        XCTAssertEqual(head?.path, "/abc")
        XCTAssertEqual(head?.contentLength, 42)
        XCTAssertNil(LiveTVHTTPHead(Data("garbage".utf8)))
        XCTAssertNil(LiveTVHTTPHead(Data("GET / HTTP/1.1\r\nContent-Length: -1".utf8)))
    }

    func testOnlyTheExactTokenOpens() {
        XCTAssertTrue(LiveTVPhoneLink.sameToken("/abc123", "/abc123"))
        XCTAssertTrue(LiveTVPhoneLink.sameToken("/abc123?x=1", "/abc123"))
        XCTAssertFalse(LiveTVPhoneLink.sameToken("/abc124", "/abc123"))
        XCTAssertFalse(LiveTVPhoneLink.sameToken("/abc12", "/abc123"))
        XCTAssertFalse(LiveTVPhoneLink.sameToken("/", "/abc123"))
    }

    /// The whole restore path over the network: the page, a wrong address,
    /// a file that isn't a backup, then the backup.
    @MainActor
    func testThePhoneCanUploadABackup() async throws {
        let ready = expectation(description: "ready")
        let received = expectation(description: "received")
        received.assertForOverFulfill = false
        // A skip must not leave `received` unwaited (XCTest fails that).
        func skip(_ reason: String) async -> XCTSkip {
            received.fulfill()
            await fulfillment(of: [received], timeout: 1)
            return XCTSkip(reason)
        }
        var address: URL?
        var noNetwork = false
        var upload: Data?
        let link = try XCTUnwrap(LiveTVPhoneLink(mode: .receive) { event in
            switch event {
            case .ready(let url): address = url; ready.fulfill()
            case .noNetwork, .failed: noNetwork = true; ready.fulfill()
            case .received(let data): upload = data; received.fulfill()
            case .sent: break
            }
        })
        link.start()
        defer { link.stop() }
        await fulfillment(of: [ready], timeout: 10)
        if noNetwork { throw await skip("No local network address on this machine") }
        let url = try XCTUnwrap(address)
        XCTAssertTrue(url.path.hasSuffix(link.token))

        // CI's Mac VMs can drop a connection to their own LAN address before
        // any server code runs (-1005 every night on xcode-27). Only this
        // first request may skip; a failure after it is a real one.
        let page: Data, pageResponse: URLResponse
        do {
            (page, pageResponse) = try await URLSession.shared.data(from: url)
        } catch let error as URLError
            where [.networkConnectionLost, .cannotConnectToHost, .timedOut, .notConnectedToInternet].contains(error.code) {
            throw await skip("This machine can't reach its own address \(url.host ?? "?") (\(error.code.rawValue))")
        }
        XCTAssertEqual((pageResponse as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: page, as: UTF8.self).contains("Restore Live TV"))

        let wrong = url.deletingLastPathComponent().appendingPathComponent("not-the-token")
        let (_, wrongResponse) = try await URLSession.shared.data(from: wrong)
        XCTAssertEqual((wrongResponse as? HTTPURLResponse)?.statusCode, 404)

        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        let (_, junkResponse) = try await URLSession.shared.upload(for: post, from: Data("a photo".utf8))
        XCTAssertEqual((junkResponse as? HTTPURLResponse)?.statusCode, 400)

        let (defaults, keychain) = try sampleSetup()
        let file = try LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(defaults: defaults, keychain: keychain),
                                                password: "correct horse", rounds: rounds)
        let (_, okResponse) = try await URLSession.shared.upload(for: post, from: file)
        XCTAssertEqual((okResponse as? HTTPURLResponse)?.statusCode, 200)
        await fulfillment(of: [received], timeout: 10)
        XCTAssertEqual(upload, file)

        let (_, againResponse) = try await URLSession.shared.upload(for: post, from: file)
        XCTAssertEqual((againResponse as? HTTPURLResponse)?.statusCode, 409, "one backup per code")
    }
}
#endif
