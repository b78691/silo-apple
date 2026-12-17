#if os(tvOS)
import XCTest
@testable import Silo

/// Genres, search, On now, per-channel memory, channel edits, reminders and
/// the account notice.
final class LiveTVFeatureTests: XCTestCase {
    private var world: LiveTVTestWorld!
    private let t0 = Date(timeIntervalSince1970: 1_796_716_800)

    override func setUp() { world = LiveTVTestWorld() }
    override func tearDown() async throws { await world.tearDown() }

    // MARK: Genres

    func testGuideCategoriesMapToGenres() {
        XCTAssertEqual(LiveTVGenre.from(category: "Sports"), .sports)
        XCTAssertEqual(LiveTVGenre.from(category: "Football"), .sports)
        XCTAssertEqual(LiveTVGenre.from(category: "News / Current affairs"), .news)
        XCTAssertEqual(LiveTVGenre.from(category: "Movie / Drama"), .movies)
        XCTAssertEqual(LiveTVGenre.from(category: "Children's"), .kids)
        XCTAssertEqual(LiveTVGenre.from(category: "Documentary"), .documentary)
        XCTAssertEqual(LiveTVGenre.from(category: "Comedy"), .entertainment)
        XCTAssertEqual(LiveTVGenre.from(category: "Pop music"), .music)
        XCTAssertEqual(LiveTVGenre.from(category: "Shopping"), .none)
        XCTAssertEqual(LiveTVGenre.from(category: nil), .none)
    }

    func testTheParserReadsTheFirstCategory() {
        let xml = """
        <tv><programme start="20261208060000 +0000" stop="20261208070000 +0000" channel="c">
        <title>Match</title><category lang="en">Sports</category><category>Football</category></programme></tv>
        """
        let parser = XMLTVStreamParser()
        var events: [XMLTVStreamParser.Event] = []
        Array(xml.utf8).withUnsafeBytes { parser.feed($0) { events.append($0) } }
        parser.finish { events.append($0) }
        guard case .programme(let record) = events.first else { return XCTFail("expected a programme") }
        XCTAssertEqual(record.category, "Sports")
    }

    // MARK: Search and On now

    private func storeGuide() async throws -> LiveTVAccount {
        let account = try world.addAccount()
        try await world.store.replaceLineup(
            accountID: account.id, categories: [XtreamCategory(id: "1", name: "UK")],
            streams: [XtreamLiveStream(streamID: 1, number: 101, name: "UK: Sports One", epgChannelID: "s1", categoryID: "1"),
                      XtreamLiveStream(streamID: 2, number: 102, name: "UK: News 24", epgChannelID: "n1", categoryID: "1")]
        )
        let gen = await world.store.beginGuideImport()
        func p(_ key: String, _ from: Double, _ minutes: Double, _ title: String, _ genre: LiveTVGenre) -> LiveTVProgramme {
            LiveTVProgramme(channelKey: key, start: t0.addingTimeInterval(from * 60),
                            stop: t0.addingTimeInterval((from + minutes) * 60), title: title, genre: genre)
        }
        try await world.store.insertProgrammes([
            p("s1", -120, 60, "Match of the Day (earlier)", .sports),
            p("s1", -30, 90, "Match of the Day", .sports),
            p("s1", 60, 60, "Match of the Day Extra", .sports),
            p("n1", -30, 60, "The News", .news),
        ], accountID: account.id, generation: gen)
        try await world.store.finishGuideImport(accountID: account.id, generation: gen)
        return account
    }

    func testProgrammeSearchPutsWhatIsOnFirstThenWhatIsComing() async throws {
        let account = try await storeGuide()
        let found = try await world.store.searchProgrammes(accountID: account.id, title: "match of",
                                                           from: t0.addingTimeInterval(-86_400), now: t0, limit: 10)
        XCTAssertEqual(found.map(\.1.title), ["Match of the Day", "Match of the Day Extra", "Match of the Day (earlier)"])
        XCTAssertEqual(found.first?.0.streamID, 1)
        XCTAssertEqual(found.first?.1.genre, .sports, "the genre is stored with the listing")
        // LIKE wildcards in what was typed match literally.
        let none = try await world.store.searchProgrammes(accountID: account.id, title: "%", from: .distantPast,
                                                          now: t0, limit: 10)
        XCTAssertTrue(none.isEmpty)
    }

    func testOnNowFindsTheChannelsAiringAGenre() async throws {
        let account = try await storeGuide()
        let sports = try await world.store.keysAiring(accountID: account.id, genre: .sports, at: t0)
        XCTAssertEqual(sports, ["s1"])
        let news = try await world.store.keysAiring(accountID: account.id, genre: .news, at: t0)
        XCTAssertEqual(news, ["n1"])
        let kids = try await world.store.keysAiring(accountID: account.id, genre: .kids, at: t0)
        XCTAssertTrue(kids.isEmpty)
    }

    func testChannelSearchUsesTheUsersNamesAndLeavesHiddenOnesOut() async throws {
        let account = try await storeGuide()
        let source = LiveTVStoreGuideSource(accountID: account.id, store: world.store, accounts: world.accounts,
                                            settings: world.settings)
        world.accounts.setChannelName("Arena", streamID: 1, accountID: account.id)
        let renamed = await source.searchChannels("arena", limit: 10)
        XCTAssertEqual(renamed.map(\.streamID), [1])
        world.accounts.setChannelHidden(1, true, accountID: account.id)
        let hidden = await source.searchChannels("arena", limit: 10)
        XCTAssertTrue(hidden.isEmpty)
        let byNumber = await source.searchChannels("102", limit: 10)
        XCTAssertEqual(byNumber.map(\.streamID), [2])
    }

    // MARK: Channel edits

    func testCustomGroupsHiddenChannelsAndNames() async throws {
        let account = try await storeGuide()
        let source = LiveTVStoreGuideSource(accountID: account.id, store: world.store, accounts: world.accounts,
                                            settings: world.settings)
        let group = world.accounts.addCustomGroup(named: "  Football  ", accountID: account.id)
        XCTAssertEqual(group.name, "Football")
        world.accounts.setChannel(2, inGroup: group.id, true, accountID: account.id)
        world.accounts.setChannel(1, inGroup: group.id, true, accountID: account.id)
        let categories = await source.categories()
        let mine = try XCTUnwrap(categories.first { $0.kind == .custom(group.id) })
        XCTAssertEqual(mine.count, 2)
        let rows = await source.channels(in: mine)
        XCTAssertEqual(rows.map(\.streamID), [2, 1], "the user's order")

        world.accounts.setChannelName("My Sports", streamID: 1, accountID: account.id)
        world.accounts.setChannelHidden(2, true, accountID: account.id)
        let after = await source.channels(in: mine)
        XCTAssertEqual(after.map(\.name), ["My Sports"])
        world.accounts.setChannelName("", streamID: 1, accountID: account.id)
        XCTAssertNil(world.accounts.channelNames(account.id)[1], "an empty name restores the provider's")
    }

    func testTheGuideSeesAFavouriteAddedElsewhere() async throws {
        let account = try await storeGuide()
        let source = LiveTVStoreGuideSource(accountID: account.id, store: world.store, accounts: world.accounts,
                                            settings: world.settings)
        let found = await source.searchChannels("102", limit: 1)
        let channel = try XCTUnwrap(found.first)
        XCTAssertFalse(source.isFavourite(channel))
        // The player's button writes to the account store, not through the guide.
        world.accounts.setFavourite(channel.streamID, true, accountID: account.id)
        XCTAssertTrue(source.isFavourite(channel))
        world.accounts.setFavouritesOrder([], accountID: account.id)
        XCTAssertFalse(source.isFavourite(channel))
    }

    // MARK: Per-channel memory

    func testChannelPrefsAreKeptPerChannelAndCapped() {
        let prefs = LiveTVChannelPrefs(settings: world.settings)
        prefs.update(accountID: "a", streamID: 1) { $0.audioLanguage = "en"; $0.format = "ts" }
        XCTAssertEqual(prefs.entry(accountID: "a", streamID: 1).audioLanguage, "en")
        XCTAssertNil(prefs.entry(accountID: "a", streamID: 2).audioLanguage)
        for id in 2...(LiveTVChannelPrefs.capacity + 5) {
            prefs.update(accountID: "a", streamID: id) { $0.subtitleLanguage = LiveTVChannelPrefs.subtitlesOff }
        }
        XCTAssertNil(prefs.entry(accountID: "a", streamID: 1).format, "the oldest entries go first")
        prefs.removeAccount("a")
        XCTAssertNil(prefs.entry(accountID: "a", streamID: 10).subtitleLanguage)
    }

    // MARK: Reminders and notices

    @MainActor
    func testRemindersComeDueAsTheProgrammeStarts() {
        var clock = t0
        let reminders = LiveTVReminders(settings: world.settings, now: { clock })
        let channel = LiveTVChannel(accountID: "a", streamID: 7, number: 7, name: "Seven", iconURL: nil, epgChannelID: nil,
                                    categoryID: nil, hasArchive: false, archiveDays: 0, isAdult: false)
        let show = LiveTVProgramme(channelKey: "k", start: t0.addingTimeInterval(600), stop: t0.addingTimeInterval(3600),
                                   title: "Show")
        reminders.toggle(channel: channel, programme: show)
        XCTAssertTrue(reminders.isSet(accountID: "a", streamID: 7, start: show.start))
        reminders.check()
        XCTAssertNil(reminders.due, "not yet")
        clock = t0.addingTimeInterval(600 - LiveTVReminders.lead + 1)
        reminders.check()
        XCTAssertEqual(reminders.due?.title, "Show")
        XCTAssertFalse(reminders.isSet(accountID: "a", streamID: 7, start: show.start), "announced once")
        reminders.dismissDue()
        XCTAssertNil(reminders.due)
    }

    @MainActor
    func testTheAccountNoticeWarnsAWeekAhead() {
        let calendar = Calendar(identifier: .gregorian)
        XCTAssertNil(LiveTVGuideModel.expiryNotice(expires: t0.addingTimeInterval(10 * 86_400), now: t0, calendar: calendar))
        XCTAssertNotNil(LiveTVGuideModel.expiryNotice(expires: t0.addingTimeInterval(5 * 86_400), now: t0, calendar: calendar))
        XCTAssertNotNil(LiveTVGuideModel.expiryNotice(expires: t0.addingTimeInterval(-60), now: t0, calendar: calendar))
    }

    // MARK: Remote

    func testLeftAndRightDefaultToPreviousChannelAndTheMiniGuide() {
        let suite = "livetv.test.leftRight.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(settings.playerLeftRight, .previousAndGuide)
        settings.playerLeftRight = .skip
        XCTAssertEqual(LiveTVSettings(defaults: UserDefaults(suiteName: suite)!).playerLeftRight, .skip)
        for choice in LiveTVSettings.PlayerLeftRight.allCases {
            XCTAssertFalse(LiveTVSettingsView.leftRightLabel(choice).isEmpty)
        }
    }

    // MARK: Sync status

    func testTheGuideDownloadShowsAPercentOrTheMegabytes() {
        let mb: Int64 = 1_048_576
        XCTAssertEqual(LiveTVSyncActivity.guideDownload(received: 0, expected: nil).text, "Downloading TV guide…")
        XCTAssertEqual(LiveTVSyncActivity.guideDownload(received: 40 * mb, expected: 100 * mb).text, "Downloading TV guide · 40%")
        // Never 100% while it is still downloading.
        XCTAssertEqual(LiveTVSyncActivity.guideDownload(received: 100 * mb, expected: 100 * mb).text, "Downloading TV guide · 99%")
        // No size from the server, or more bytes than it said (compressed).
        XCTAssertEqual(LiveTVSyncActivity.guideDownload(received: 12 * mb + 5, expected: nil).text, "Downloading TV guide · 12 MB")
        XCTAssertEqual(LiveTVSyncActivity.guideDownload(received: 30 * mb, expected: 20 * mb).text, "Downloading TV guide · 30 MB")
    }
}
#endif
