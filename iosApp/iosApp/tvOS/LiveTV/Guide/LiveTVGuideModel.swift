#if os(tvOS)
import Foundation
import Observation
import SwiftUI

/// What has focus in the guide. Drives the hero and the sidebar/grid mode.
enum LiveTVGuideFocus: Hashable {
    case category(String)
    case channel(Int)
    case cell(LiveTVGuideCellID)
    case toolbar(String)
    case hero(String)
}

struct LiveTVGuideFocusRequest: Equatable {
    var target: LiveTVGuideFocus
    var id: Int
}

/// Asks the grid to scroll a channel's row into view (Back from the player).
struct LiveTVGuideRowScroll: Equatable {
    var streamID: Int
    var id: Int
}

/// The channel and programme the hero describes on screen.
struct LiveTVGuideHeroContent: Equatable {
    var channel: LiveTVChannel?
    var programme: LiveTVProgramme?
}

struct LiveTVGuideCellID: Hashable {
    var streamID: Int
    var start: Date
}

/// State behind the guide screen. Reads only the local cache: no provider
/// request happens while browsing.
@MainActor
@Observable
final class LiveTVGuideModel {
    enum Mode: Equatable { case sidebar, grid }

    let source: LiveTVGuideSource
    private let clock: () -> Date

    private(set) var categories: [LiveTVGuideCategory] = []
    private(set) var selectedCategoryID: String?
    private(set) var channels: [LiveTVChannel] = []
    /// Bumped when another group's rows replace these (not on a reload), so
    /// the grid cross-fades to them.
    private(set) var listRevision = 0
    private(set) var isLoading = true
    /// Listings for loaded rows, keyed by guide key, covering the day window.
    /// Not observed as a whole: each row observes only its own entry
    /// (`LiveTVGuideRowListings`), so a batch of rows loading, a trim or an
    /// archive fill redraws just the rows it changed, not every row on screen.
    @ObservationIgnored private(set) var listings: [String: [LiveTVProgramme]] = [:] {
        didSet {
            for (key, row) in rowListings where listings[key] != oldValue[key] {
                row.programmes = listings[key]
            }
        }
    }
    /// The observed copy of each row's listings, made when a row first reads.
    @ObservationIgnored private var rowListings: [String: LiveTVGuideRowListings] = [:]
    /// Whether each row is the hero's, observed by that row alone, so moving
    /// up or down redraws the two rows that change rather than all of them.
    @ObservationIgnored private var heroFlags: [Int: LiveTVGuideRowFlag] = [:]
    @ObservationIgnored private var requestedKeys: Set<String> = []
    /// Locked groups opened with the PIN this session.
    @ObservationIgnored private var unlockedCategoryIDs: Set<String> = []
    @ObservationIgnored private var pendingRows: [LiveTVChannel] = []
    /// Row keys in the order their listings loaded, oldest first, for the cap.
    @ObservationIgnored private var loadOrder: [String] = []
    /// Rows whose listings stay in memory; older ones reload when they scroll
    /// back into view. Bounds memory on a group of thousands of channels.
    static let maxLoadedRows = 300
    /// `channels` index by stream id, for focus moves on a very large group.
    @ObservationIgnored private var channelIndex: [Int: Int] = [:]
    @ObservationIgnored private var flushScheduled = false
    @ObservationIgnored private var pendingSelection: Task<Void, Never>?

    var mode: Mode = .sidebar
    /// Until when the groups keep focus while they come back (Back, the
    /// ‹ group button, Left from the channel column). The programme cells
    /// stay focusable behind the groups (Right enters the grid), and as the
    /// ‹ group button switched off, the focus engine could drop focus on one
    /// of them for a moment: that put the guide straight back in grid mode,
    /// the groups switched off again, and Back never left the grid.
    @ObservationIgnored private var sidebarHeldUntil: Date?
    /// The longest `sidebarHeldUntil` lasts: focus lands on the group within
    /// a few frames, which lets go of it sooner.
    nonisolated static let sidebarHold: TimeInterval = 1.5

    /// Back to the groups, with focus on the selected one.
    func showSidebar() {
        LiveTVCrashRecorder.note("back to groups")
        setMode(.sidebar)
        // No group to go to: nothing to hold the groups up for.
        guard let id = selectedCategoryID ?? categories.first?.id else { return }
        sidebarHeldUntil = clock().addingTimeInterval(Self.sidebarHold)
        requestFocus(.category(id))
    }

    /// The view gave up moving focus onto the groups: the hold ends now
    /// rather than leaving programme focus ignored for the rest of it (the
    /// view then reports where focus is, so a programme brings the grid back).
    func endSidebarHold() {
        sidebarHeldUntil = nil
    }

    /// Writes `mode` only when it changes: every view reading it redraws on
    /// a write, and focus moves (dozens a second with a direction held)
    /// wrote it on every move.
    private func setMode(_ new: Mode) {
        if mode != new { mode = new }
    }

    /// The programme the hero describes, set as focus moves over cells.
    private(set) var heroChannel: LiveTVChannel? {
        didSet {
            guard oldValue?.streamID != heroChannel?.streamID else { return }
            if let old = oldValue { heroFlags[old.streamID]?.isOn = false }
            if let new = heroChannel { heroFlags[new.streamID]?.isOn = true }
        }
    }
    private(set) var heroProgramme: LiveTVProgramme?
    /// What the hero draws: `heroChannel` and `heroProgramme`, at once for a
    /// single press. While presses come fast it waits until focus has rested
    /// for `heroRest`, as Silo's own Home does: laying out and cross-fading a
    /// new title on every step of a held direction took time from the scroll,
    /// for text nobody could read.
    private(set) var shownHero = LiveTVGuideHeroContent()
    @ObservationIgnored private var heroTask: Task<Void, Never>?
    nonisolated static let heroRest: TimeInterval = 0.15

    /// Brings `shownHero` up to date (see there); `quick`: once focus rests.
    private func showHero(quick: Bool = false) {
        heroTask?.cancel()
        guard quick else { return applyHero() }
        heroTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.heroRest * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.applyHero()
        }
    }

    private func applyHero() {
        let hero = LiveTVGuideHeroContent(channel: heroChannel, programme: heroProgramme)
        if shownHero != hero { shownHero = hero }
    }

    /// Days from today the guide shows (0 = today).
    private(set) var dayOffset = 0
    private(set) var now: Date
    /// Horizontal scroll of the programme track, in points from `layout.origin`.
    var scrollX: CGFloat = 0
    /// How the track's next scroll animates: shorter while focus moves
    /// quickly (a held or fast-swiped direction) so it keeps up with the
    /// selector, and with the sidebar's slide when the move also brings the
    /// grid in.
    private(set) var scrollPace: LiveTVTokens.ScrollPace = .normal
    /// Bumped when the track goes somewhere too far to slide to (another day,
    /// Jump to Now from days back): the rows and the ruler cross-fade to it.
    /// Never for a move that follows focus, whose programme has to survive it.
    private(set) var trackJump = 0
    /// The programme focus was last on, for telling a move along a row from
    /// a move from another row.
    @ObservationIgnored private var lastCellID: LiveTVGuideCellID?
    private(set) var layout: LiveTVGuideLayout
    /// Bumped to ask the view to move focus (Jump to Now, entering the grid).
    private(set) var focusRequest: LiveTVGuideFocusRequest?
    /// Bumped to ask the grid to scroll a row into view.
    private(set) var rowScrollRequest: LiveTVGuideRowScroll?

    init(source: LiveTVGuideSource, clock: @escaping () -> Date = { Date() }) {
        self.source = source
        self.clock = clock
        let now = clock()
        self.now = now
        let anchor = LiveTVGuideLayout.origin(for: now)
        let layout = LiveTVGuideLayout(origin: anchor.addingTimeInterval(-Self.pastSpan))
        self.anchor = anchor
        self.layout = layout
        scrollX = max(layout.x(for: anchor) - Self.leftLead, 0)
    }

    /// How far back Today's timeline reaches: Left from the programme on now
    /// keeps going into the past (catch-up plays what the archive has).
    static let pastSpan: TimeInterval = 2 * 86_400

    /// Half an hour of the past stays visible left of the focused programme
    /// (and left of now when the guide opens on Today), so the programme
    /// before is on screen: Left reaches it the way Right reaches the next.
    nonisolated static let leftLead: CGFloat = 30 * LiveTVTokens.Guide.pointsPerMinute

    /// Where the day opens: now's half hour on Today, the day's start after.
    private(set) var anchor: Date

    /// Where the track opens: half an hour before `anchor` on Today (with
    /// the past to its left), the day's start after.
    var homeScrollX: CGFloat { max(layout.x(for: anchor) - (dayOffset == 0 ? Self.leftLead : 0), 0) }

    /// The width of a day on the track.
    private var dayWidth: CGFloat { CGFloat(24 * 60) * layout.pointsPerMinute }

    /// The date the visible track is about (the toolbar's day): past the
    /// half-hour lead at its left edge.
    var visibleDate: Date { layout.date(atX: scrollX + (dayOffset == 0 ? Self.leftLead : 0)) }

    var selectedCategory: LiveTVGuideCategory? {
        categories.first { $0.id == selectedCategoryID }
    }

    /// The window the rows load: from the start of the track (two days back
    /// on Today) to a day past the anchor.
    private var dayWindow: DateInterval {
        DateInterval(start: layout.origin.addingTimeInterval(-6 * 3600), end: anchor.addingTimeInterval(24 * 3600))
    }

    // MARK: Loading

    func load(preferredCategoryID: String? = nil) async {
        isLoading = true
        categories = withUnlocks(await source.categories())
        // Per account (two providers share no group ids); the older shared key
        // is read once so an upgrade keeps the group.
        // "Open Live TV Here" (a category's hold card) wins over the last one shown.
        let preferred = preferredCategoryID ?? LiveTVAccountStore.shared.startCategory(source.accountID)
            ?? LiveTVAccountStore.shared.lastCategory(source.accountID)
            ?? LiveTVSettings.shared.defaults.string(forKey: "livetv.lastCategory")
        let initial = categories.first { $0.id == preferred && !$0.isLocked }
            ?? categories.first { if case .provider = $0.kind { return !$0.isLocked && $0.count > 0 } else { return false } }
            ?? categories.first { $0.kind == .all }
        await select(initial)
        isLoading = false
        await refreshNotice()
    }

    func select(_ category: LiveTVGuideCategory?) async {
        guard let category, !category.isLocked else { return }
        selectedCategoryID = category.id
        LiveTVAccountStore.shared.setLastCategory(category.id, accountID: source.accountID)
        let loaded = await filtered(await source.channels(in: category))
        // A later selection may have replaced this one while it loaded.
        guard selectedCategoryID == category.id else { return }
        setChannels(loaded)
        LiveTVCrashRecorder.note("group \(category.id): \(channels.count) channels")
        listRevision += 1
        resetRowState()
        listings = [:]
        requestedKeys = []
        loadOrder = []
        moveTrack(to: homeScrollX)
        await loadRows(Array(channels.prefix(12)))
        updateHeroToFirstLive()
    }

    /// Re-reads the cache after a sync changed it (new channels, or a new
    /// guide), keeping the category, scroll position, day, hero and focus.
    /// The new rows' listings are read before anything on screen changes,
    /// so rows never flash empty and the focused cell survives.
    func reload() async {
        LiveTVCrashRecorder.note("reload")
        let newCategories = withUnlocks(await source.categories())
        guard let current = selectedCategoryID.flatMap({ id in newCategories.first { $0.id == id && !$0.isLocked } })
        else {
            // The selected group is gone (or now locked): start over.
            await load()
            return
        }
        let origin = layout.origin
        // Each channel once (as `setChannels` keeps them), so the first 12 are 12 rows.
        var unique = Set<Int>()
        let loaded = await filtered(await source.channels(in: current)).filter { unique.insert($0.streamID).inserted }
        var seen = Set<String>()
        let rows = loaded.enumerated().filter { index, channel in
            (index < 12 || requestedKeys.contains(channel.guideKey)) && seen.insert(channel.guideKey).inserted
        }.map(\.element)
        let window = dayWindow
        var result: [String: [LiveTVProgramme]] = [:]
        if !rows.isEmpty {
            result = await source.programmes(for: rows, from: window.start, to: window.end)
        }
        // The user picked another group or day meanwhile: that load wins.
        guard selectedCategoryID == current.id, layout.origin == origin else { return }

        var fresh: [String: [LiveTVProgramme]] = [:]
        for row in rows { fresh[row.guideKey] = result[row.guideKey] ?? [] }
        // Rows that loaded while this read ran are already current.
        for (key, value) in listings where fresh[key] == nil && requestedKeys.contains(key) { fresh[key] = value }
        categories = newCategories
        setChannels(loaded)
        listings = fresh
        requestedKeys.formUnion(fresh.keys)
        // Keep the load order of rows already in memory; new ones are newest.
        let known = Set(loadOrder)
        loadOrder = loadOrder.filter { fresh[$0] != nil } + rows.map(\.guideKey).filter { !known.contains($0) }
        trimListings()
        refreshHero()
        await refreshNotice()
    }

    /// Each channel once: the rows are a lazy stack keyed by stream id, and
    /// a stream listed twice (one of your groups, a provider listing it
    /// twice) gave two rows the same id, which a lazy stack can crash on
    /// while it scrolls quickly.
    private func setChannels(_ list: [LiveTVChannel]) {
        var seen = Set<Int>()
        let unique = list.filter { seen.insert($0.streamID).inserted }
        channels = unique
        channelIndex = Dictionary(unique.enumerated().map { ($1.streamID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Drops the listings of the rows loaded longest ago once more than
    /// `maxLoadedRows` are in memory (never the hero's row). They are
    /// requested again if they scroll back into view.
    private func trimListings() {
        let excess = listings.count - Self.maxLoadedRows
        guard excess > 0 else { return }
        let protected = heroChannel?.guideKey
        var kept = listings
        var removed = 0
        for key in loadOrder where removed < excess && key != protected && kept[key] != nil {
            kept[key] = nil
            requestedKeys.remove(key)
            removed += 1
        }
        loadOrder.removeAll { kept[$0] == nil }
        listings = kept
    }

    /// Opens a locked group after the PIN was entered (for this session).
    func unlock(_ category: LiveTVGuideCategory) async {
        unlockedCategoryIDs.insert(category.id)
        categories = withUnlocks(categories)
        await select(categories.first { $0.id == category.id })
    }

    private func withUnlocks(_ list: [LiveTVGuideCategory]) -> [LiveTVGuideCategory] {
        list.map { category in
            var category = category
            if unlockedCategoryIDs.contains(category.id) { category.isLocked = false }
            return category
        }
    }

    /// Rows loaded ahead of the one coming into view, so scrolling down meets
    /// rows that are already filled in.
    static let prefetchRows = 8

    /// A row scrolled into view: load its listings and the next few rows'
    /// (batched with neighbours, one query per batch).
    func rowAppeared(_ channel: LiveTVChannel) {
        var wanted = [channel]
        if let index = channelIndex[channel.streamID] {
            let end = min(index + 1 + Self.prefetchRows, channels.count)
            if index + 1 < end { wanted += channels[(index + 1)..<end] }
        }
        for row in wanted where !requestedKeys.contains(row.guideKey) {
            requestedKeys.insert(row.guideKey)
            pendingRows.append(row)
        }
        guard !pendingRows.isEmpty, !flushScheduled else { return }
        flushScheduled = true
        Task { @MainActor in
            await Task.yield()
            let batch = pendingRows
            pendingRows = []
            flushScheduled = false
            await loadRows(batch, alreadyRequested: true)
        }
    }

    private func loadRows(_ rows: [LiveTVChannel], alreadyRequested: Bool = false) async {
        let needed = alreadyRequested ? rows : rows.filter { !requestedKeys.contains($0.guideKey) }
        guard !needed.isEmpty else { return }
        needed.forEach { requestedKeys.insert($0.guideKey) }
        let origin = layout.origin
        let window = dayWindow
        let result = await source.programmes(for: needed, from: window.start, to: window.end)
        // The day changed meanwhile: these listings are for the old one (the
        // new day's rows are requested afresh).
        guard layout.origin == origin else { return }
        // One write, so the grid redraws once per batch rather than per row.
        var updated = listings
        for channel in needed { updated[channel.guideKey] = result[channel.guideKey] ?? [] }
        listings = updated
        let keys = needed.map(\.guideKey)
        let fresh = Set(keys)
        loadOrder.removeAll { fresh.contains($0) }
        loadOrder.append(contentsOf: keys)
        trimListings()
    }

    /// The row's listings; a view reading them redraws when this row's change.
    func programmes(for channel: LiveTVChannel) -> [LiveTVProgramme] {
        rowListing(channel.guideKey).programmes ?? []
    }

    func isLoaded(_ channel: LiveTVChannel) -> Bool { rowListing(channel.guideKey).programmes != nil }

    /// Whether `channel`'s row is the hero's (the row's channel cell lights
    /// up); a view reading it redraws only when this row's answer changes.
    func isHeroRow(_ channel: LiveTVChannel) -> Bool {
        if let flag = heroFlags[channel.streamID] { return flag.isOn }
        let flag = LiveTVGuideRowFlag(isOn: heroChannel?.streamID == channel.streamID)
        heroFlags[channel.streamID] = flag
        return flag.isOn
    }

    private func rowListing(_ key: String) -> LiveTVGuideRowListings {
        if let row = rowListings[key] { return row }
        let row = LiveTVGuideRowListings(programmes: listings[key])
        rowListings[key] = row
        return row
    }

    /// Another group's rows replace these: the per-row copies start afresh.
    private func resetRowState() {
        rowListings = [:]
        heroFlags = [:]
    }

    // MARK: Time

    func tick() {
        now = clock()
        followNowIfIdle()
    }

    /// The toolbar's ‹ ›. On Today they move a day along its timeline (back
    /// as far as two days ago, forward to now) before changing the page; on
    /// a later day they page.
    func shiftDay(by delta: Int) async {
        if dayOffset == 0 {
            if delta < 0 {
                moveTrack(to: max(scrollX - dayWidth, 0))
                // The row in focus brings its archive if its guide has no past.
                if let hero = heroChannel { fillPastFromArchive(for: hero) }
                return
            }
            if scrollX < homeScrollX - 1 {
                moveTrack(to: min(scrollX + dayWidth, homeScrollX))
                return
            }
        }
        await setDay(dayOffset + delta)
    }

    /// Today (0, with the past two days to its left) or a day ahead (1…6).
    /// `force` rebuilds Today on a new anchor (Jump to Now after time has
    /// moved on).
    func setDay(_ requested: Int, force: Bool = false) async {
        let next = min(max(requested, 0), 6)
        guard force || next != dayOffset else { return }
        dayOffset = next
        LiveTVCrashRecorder.note("day \(next)")
        let base = LiveTVGuideLayout.origin(for: clock())
        anchor = base.addingTimeInterval(TimeInterval(next) * 86_400)
        layout = LiveTVGuideLayout(origin: next == 0 ? anchor.addingTimeInterval(-Self.pastSpan) : anchor)
        trackJump += 1
        scrollTrack(to: homeScrollX)
        listings = [:]
        requestedKeys = []
        loadOrder = []
        await loadRows(Array(channels.prefix(12)))
    }

    func jumpToNow() async {
        // The same anchor: just scroll home. Time moved on: rebuild Today.
        if dayOffset == 0, LiveTVGuideLayout.origin(for: clock()) == anchor {
            moveTrack(to: homeScrollX)
        } else {
            await setDay(0, force: true)
        }
        enterGrid()
    }

    /// Moves focus into the grid, on the first row's current programme.
    /// Does nothing on an empty group (there would be nothing to focus).
    func enterGrid() {
        LiveTVCrashRecorder.note("enter grid (\(channels.count) channels)")
        guard let first = channels.first else { return }
        sidebarHeldUntil = nil
        setMode(.grid)
        requestFocus(.cell(entryCell(on: first)))
    }

    /// The cell to land on in a row: the programme airing now, else the next
    /// one, else the first drawn; the row's placeholder when it has none.
    func entryCell(on channel: LiveTVChannel) -> LiveTVGuideCellID {
        let drawn = programmes(for: channel).filter { $0.stop > layout.origin }
        let target = drawn.first { $0.isAiring(at: now) } ?? drawn.first { $0.start >= now } ?? drawn.first
        return LiveTVGuideCellID(streamID: channel.streamID, start: target?.start ?? layout.origin)
    }

    /// Back from the full-screen player: the selector goes to the programme
    /// on now on the channel that was playing (the last one zapped to), with
    /// its row scrolled into view and the track back on now. A channel that
    /// isn't in the group on screen leaves the guide as it was.
    func returnFocus(to channel: LiveTVChannel) async {
        guard channel.accountID == source.accountID, channelIndex[channel.streamID] != nil else { return }
        if dayOffset != 0 { await setDay(0, force: true) }
        guard let index = channelIndex[channel.streamID], channels.indices.contains(index) else { return }
        let row = channels[index]
        await loadRows([row])
        sidebarHeldUntil = nil
        let entersGrid = mode != .grid
        setMode(.grid)
        moveTrack(to: homeScrollX, pace: entersGrid ? .layout : .normal)
        heroChannel = row
        heroProgramme = liveProgramme(on: row)
        showHero()
        rowScrollRequest = LiveTVGuideRowScroll(streamID: row.streamID, id: (rowScrollRequest?.id ?? 0) + 1)
        // The row has to be drawn before its cell can take focus.
        try? await Task.sleep(nanoseconds: 80_000_000)
        requestFocus(.cell(entryCell(on: row)))
    }

    // MARK: Focus and hero

    func requestFocus(_ target: LiveTVGuideFocus) {
        focusRequest = LiveTVGuideFocusRequest(target: target, id: (focusRequest?.id ?? 0) + 1)
    }

    func liveProgramme(on channel: LiveTVChannel) -> LiveTVProgramme? {
        programmes(for: channel).first { $0.isAiring(at: now) }
    }

    func focusMoved(to focus: LiveTVGuideFocus?) {
        guard let focus else { return }
        noteFocus(focus)
        let moved = clock()
        let quick = moved.timeIntervalSince(lastMove) < Self.quickMoveInterval
        lastMove = moved
        switch focus {
        case .cell(let id):
            // The groups are coming back (see `sidebarHeldUntil`): a
            // programme focus passes through on the way doesn't bring the
            // grid back.
            if mode == .sidebar, let until = sidebarHeldUntil, moved < until { return }
            sidebarHeldUntil = nil
            let entersGrid = mode != .grid
            setMode(.grid)
            guard let index = channelIndex[id.streamID], channels.indices.contains(index) else { return }
            let channel = channels[index]
            // Up/Down onto a programme already in view leaves the track where
            // it is (a programme on now usually starts off screen to the left).
            let sameRow = lastCellID?.streamID == channel.streamID
            lastCellID = id
            heroChannel = channel
            heroProgramme = programmes(for: channel).first { $0.start == id.start }
                ?? programmes(for: channel).first { $0.start <= id.start && id.start < $0.stop }
            showHero(quick: quick)
            scrollToShow(heroProgramme, keepIfVisible: !sameRow,
                         pace: Self.scrollPace(entersGrid: entersGrid, quick: quick))
            fillMissingListings(for: channel)
            // On a programme that has ended (or an empty row while browsing
            // back): a catch-up row without its archive fetches it once focus
            // rests there. Resting on what's on now asks nothing.
            let inPast = heroProgramme.map { $0.stop <= now } ?? (scrollX < homeScrollX - dayWidth / 4)
            if inPast { schedulePastFill(for: channel) }
        case .channel(let streamID):
            // Left from a programme with more of the past to its left: the
            // focus engine may pick the channel column (the earlier cell is
            // off screen); go back to the programme before instead.
            if mode == .grid, dayOffset == 0, let channel = heroChannel, channel.streamID == streamID {
                let current = heroProgramme
                let before = current?.start ?? anchor
                if let previous = programmes(for: channel).last(where: { $0.start < before }) {
                    focusAfterRedraw(on: channel, previous)
                    return
                }
                // Nothing earlier in the guide: a catch-up channel fetches
                // its archive, then Left carries on into it. Focus stays put
                // meanwhile.
                if canFillPast(channel) {
                    if let current { requestFocus(.cell(LiveTVGuideCellID(streamID: streamID, start: current.start))) }
                    fillPastFromArchive(for: channel) { [weak self] in
                        guard let self, let previous = self.programmes(for: channel).last(where: { $0.start < before })
                        else { return }
                        self.focusAfterRedraw(on: channel, previous)
                    }
                    return
                }
            }
            // Left from the first column: the sidebar comes back.
            showSidebar()
        case .category(let id):
            sidebarHeldUntil = nil
            setMode(.sidebar)
            // Browsing categories previews them in the guide behind (local
            // reads only), once focus rests: a pause shorter than the time
            // between presses rebuilt the whole grid on every step down the
            // list.
            if id != selectedCategoryID, let category = categories.first(where: { $0.id == id }), !category.isLocked {
                pendingSelection?.cancel()
                pendingSelection = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled, let self, self.selectedCategoryID != category.id else { return }
                    await self.select(category)
                }
            }
        case .toolbar, .hero:
            break
        }
    }

    private func updateHeroToFirstLive() {
        heroChannel = channels.first
        heroProgramme = channels.first.flatMap { liveProgramme(on: $0) ?? programmes(for: $0).first }
        showHero()
    }

    /// After a reload: the same channel and programme with fresh data, or
    /// the first channel when the hero's channel is gone.
    private func refreshHero() {
        guard let hero = heroChannel, let channel = channels.first(where: { $0.streamID == hero.streamID }) else {
            updateHeroToFirstLive()
            return
        }
        let list = programmes(for: channel)
        heroChannel = channel
        if let shown = heroProgramme {
            heroProgramme = list.first { $0.start == shown.start } ?? list.first { $0.isAiring(at: shown.start) }
                ?? liveProgramme(on: channel)
        } else {
            heroProgramme = liveProgramme(on: channel) ?? list.first
        }
        showHero()
    }

    /// Keeps the focused cell inside the visible part of the track.
    /// `keepIfVisible`: a move from another row; a cell already partly in
    /// view doesn't scroll the track.
    func scrollToShow(_ programme: LiveTVProgramme?, viewport: CGFloat = 1920 - 88 - 314, keepIfVisible: Bool = false,
                      pace: LiveTVTokens.ScrollPace = .normal) {
        guard let programme, let cell = layout.cell(start: programme.start, stop: programme.stop) else { return }
        let target = Self.trackScroll(toShow: cell.x, width: cell.width, scroll: scrollX,
                                      visible: viewport - LiveTVTokens.Guide.rightFadeWidth, fromAnotherRow: keepIfVisible)
        if abs(target - scrollX) > 0.5 { scrollTrack(to: target, pace: pace) }
    }

    /// The pace of a scroll that follows focus onto a programme: with the
    /// sidebar's slide when the same move brings the grid in, else quick
    /// while presses come fast. Only a move that actually scrolls sets it.
    nonisolated static func scrollPace(entersGrid: Bool, quick: Bool) -> LiveTVTokens.ScrollPace {
        entersGrid ? .layout : quick ? .quick : .normal
    }

    /// Moves the track somewhere focus didn't take it: slides there when the
    /// programmes on the way are drawn, else cross-fades (`trackJump`).
    private func moveTrack(to x: CGFloat, pace: LiveTVTokens.ScrollPace = .normal) {
        if abs(x - scrollX) > LiveTVEPGGrid.drawLead { trackJump += 1 }
        scrollTrack(to: x, pace: pace)
    }

    /// Scrolls the track, setting how that move animates in the same update.
    /// Every scroll goes through here, so none inherits the pace of an
    /// earlier one (a toolbar day change after entering the grid panned on
    /// the sidebar's slide).
    private func scrollTrack(to x: CGFloat, pace: LiveTVTokens.ScrollPace = .normal) {
        if scrollPace != pace { scrollPace = pace }
        scrollX = x
    }

    /// Moves closer together than this count as moving quickly.
    nonisolated static let quickMoveInterval: TimeInterval = 0.45
    /// Going forward, this much of what follows stays in view past the
    /// programme with focus, so the selector never sits on the screen's edge
    /// and the next programme is already on screen for the next press.
    nonisolated static let lookAhead: CGFloat = 20 * LiveTVTokens.Guide.pointsPerMinute
    /// From another row, a programme counts as in view only with this much
    /// showing; a sliver at the edge scrolls like a move along the row.
    nonisolated static let minimumShown: CGFloat = 160

    /// How far the track scrolls for the cell focus has moved to.
    ///
    /// The timeline is the viewer's reference, so it moves as little and as
    /// rarely as possible. Up/Down never moves it while the programme
    /// landed on shows at all (a programme on now that began hours ago is
    /// in view by its end, title at the left edge): it used to scroll to that
    /// programme's start, which threw "now" to the far right and made the
    /// guide jump back and forth from row to row (a sliver at the edge does
    /// scroll). Left/Right move it only when the new programme isn't wholly
    /// in view (a long one: readable): going forward, far enough to show it
    /// with 20 minutes of what follows (a long one from its start, half an
    /// hour in); going back, with half an hour of the programme before it.
    nonisolated static func trackScroll(toShow x: CGFloat, width: CGFloat, scroll: CGFloat, visible: CGFloat,
                                        fromAnotherRow: Bool, lead: CGFloat = leftLead) -> CGFloat {
        let end = x + width
        let shown = min(end, scroll + visible) - max(x, scroll)
        if fromAnotherRow, shown >= min(width, minimumShown) { return scroll }
        // In view: all of a programme that fits on screen (a selector cut
        // off at the edge reads as lost), or enough of a long one to read.
        let fits = width <= visible - lead - lookAhead
        if shown >= (fits ? width - 1 : 360) { return scroll }
        if x < scroll {
            // Back: the programme whole with the half hour before it, or a long
            // one's last part.
            if fits { return max(x - lead, 0) }
            return max(end - visible * 0.6, 0)
        }
        // Forward: as little as shows it whole with a look ahead past it; a
        // long one from its start.
        if fits { return max(end + lookAhead - visible, 0) }
        return max(x - lead, 0)
    }

    // MARK: Following the clock

    /// When focus last moved: a guide left alone follows the clock.
    @ObservationIgnored private var lastMove = Date.distantPast
    /// Left alone this long on Today, the timeline moves on with the time.
    static let followNowAfter: TimeInterval = 60

    /// Today, left alone near now: as the half hour turns, the track moves
    /// with it, so the now-line stays half an hour in from the left instead
    /// of creeping to the right edge over an evening. A guide scrolled away
    /// into the past or the future is left where it is.
    private func followNowIfIdle() {
        guard dayOffset == 0, now.timeIntervalSince(lastMove) >= Self.followNowAfter else { return }
        let nearNow = scrollX >= homeScrollX - 2 * Self.leftLead && scrollX <= homeScrollX + Self.leftLead
        let current = LiveTVGuideLayout.origin(for: now)
        guard current != anchor else { return }
        anchor = current
        if nearNow, abs(scrollX - homeScrollX) > 0.5 { moveTrack(to: homeScrollX) }
    }

    /// Bumped on every favourite change so views reading it redraw.
    private(set) var favouriteRevision = 0

    func isFavourite(_ channel: LiveTVChannel) -> Bool {
        _ = favouriteRevision
        return source.isFavourite(channel)
    }

    // MARK: On now filter

    /// "On now" filter: only channels airing a programme of this genre.
    private(set) var genreFilter: LiveTVGenre?

    func setGenreFilter(_ genre: LiveTVGenre?) async {
        guard genre != genreFilter else { return }
        genreFilter = genre
        await select(selectedCategory)
    }

    private func filtered(_ list: [LiveTVChannel]) async -> [LiveTVChannel] {
        guard let genre = genreFilter else { return list }
        let keys = await source.keysAiring(genre: genre, at: clock())
        return list.filter { keys.contains($0.guideKey) }
    }

    // MARK: Account notice

    /// A warning about the account, shown in the toolbar: it expires within
    /// a week, or has expired.
    private(set) var accountNotice: String?

    private func refreshNotice() async {
        guard let expires = await source.accountStatus()?.expiresAt else {
            accountNotice = nil
            return
        }
        accountNotice = Self.expiryNotice(expires: expires, now: clock())
    }

    static func expiryNotice(expires: Date, now: Date, calendar: Calendar = .current) -> String? {
        if expires <= now { return LiveTVText.string("livetv.notice.expired", "Account expired") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: expires)).day ?? 0
        switch days {
        case ...0: return LiveTVText.string("livetv.notice.today", "Account expires today")
        case 1: return LiveTVText.string("livetv.notice.tomorrow", "Account expires tomorrow")
        case 2...7: return LiveTVText.string("livetv.notice.days", "Account expires in \(days) days")
        default: return nil
        }
    }

    // MARK: Missing listings

    @ObservationIgnored private var fillTask: Task<Void, Never>?
    /// Rows already filled from their catch-up archive this session.
    @ObservationIgnored private var archiveFilled: Set<String> = []

    /// Moving back in time on a catch-up channel whose guide doesn't reach
    /// the start of the track: its past comes from the provider's archive
    /// table (one request per channel per app run, shared with the Catch-up
    /// browser), merged into the row.
    @ObservationIgnored private var pastFillTask: Task<Void, Never>?

    /// Fills `channel`'s past once focus has rested on its row for half a
    /// second (moving through rows asks nothing).
    private func schedulePastFill(for channel: LiveTVChannel) {
        pastFillTask?.cancel()
        guard canFillPast(channel) else { return }
        pastFillTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled, self.heroChannel?.streamID == channel.streamID else { return }
            self.fillPastFromArchive(for: channel)
        }
    }

    /// A catch-up channel on Today whose guide doesn't reach the start of
    /// the track, not yet filled from its archive this session.
    private func canFillPast(_ channel: LiveTVChannel) -> Bool {
        guard dayOffset == 0, channel.hasArchive, channel.archiveDays > 0, LiveTVSettings.shared.catchUpEnabled,
              !archiveFilled.contains(channel.guideKey)
        else { return false }
        let earliest = programmes(for: channel).first?.start ?? anchor
        return earliest > layout.origin.addingTimeInterval(3600)
    }

    private func fillPastFromArchive(for channel: LiveTVChannel, then done: (() -> Void)? = nil) {
        guard canFillPast(channel) else { return }
        archiveFilled.insert(channel.guideKey)
        let origin = layout.origin
        Task { [weak self] in
            guard let self else { return }
            let archive = await LiveTVArchiveListings.shared.listings(
                for: channel, now: self.clock(), store: .shared, accounts: .shared, settings: .shared)
            guard !archive.isEmpty, self.layout.origin == origin else { return }
            var updated = self.listings
            updated[channel.guideKey] = LiveTVProgramme.normalised((updated[channel.guideKey] ?? []) + archive)
            self.listings = updated
            // Kept on screen while the rows around it are trimmed.
            if !self.loadOrder.contains(channel.guideKey) { self.loadOrder.append(channel.guideKey) }
            done?()
        }
    }

    /// Focus on `programme` in `channel`'s row once the track has scrolled to
    /// it and redrawn with its cell.
    private func focusAfterRedraw(on channel: LiveTVChannel, _ programme: LiveTVProgramme) {
        scrollToShow(programme)
        let target = LiveTVGuideFocus.cell(LiveTVGuideCellID(streamID: channel.streamID, start: programme.start))
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            self?.requestFocus(target)
        }
    }

    /// "Fill in missing guide": resting on a row with no listings asks the
    /// provider for that one channel (debounced and cached by
    /// `LiveTVGuideFallback`), then redraws the row and keeps focus on it.
    private func fillMissingListings(for channel: LiveTVChannel) {
        fillTask?.cancel()
        guard LiveTVSettings.shared.fillMissingGuide, isLoaded(channel), programmes(for: channel).isEmpty else { return }
        fillTask = Task { [weak self] in
            guard let self, await self.source.fillListings(for: channel), !Task.isCancelled else { return }
            self.requestedKeys.remove(channel.guideKey)
            await self.loadRows([channel])
            if self.heroChannel?.streamID == channel.streamID {
                self.heroProgramme = self.liveProgramme(on: channel)
                self.showHero()
                self.requestFocus(.cell(self.entryCell(on: channel)))
            }
        }
    }

    // MARK: Channel edits

    func customGroups() -> [LiveTVCustomGroup] {
        LiveTVAccountStore.shared.customGroups(source.accountID)
    }

    /// Hides a channel everywhere (Settings › Channels › Hidden channels
    /// brings it back).
    func hide(_ channel: LiveTVChannel) async {
        LiveTVAccountStore.shared.setChannelHidden(channel.streamID, true, accountID: source.accountID)
        await reload()
    }

    /// Renames a channel; an empty name restores the provider's.
    func rename(_ channel: LiveTVChannel, to name: String) async {
        LiveTVAccountStore.shared.setChannelName(name, streamID: channel.streamID, accountID: source.accountID)
        await reload()
    }

    func add(_ channel: LiveTVChannel, toGroup groupID: String) async {
        LiveTVAccountStore.shared.setChannel(channel.streamID, inGroup: groupID, true, accountID: source.accountID)
        await reload()
    }

    func addToNewGroup(_ channel: LiveTVChannel, named name: String) async {
        let group = LiveTVAccountStore.shared.addCustomGroup(named: name, accountID: source.accountID)
        await add(channel, toGroup: group.id)
    }

    func toggleFavourite(_ channel: LiveTVChannel) {
        source.setFavourite(channel, !source.isFavourite(channel))
        favouriteRevision += 1
        if let index = categories.firstIndex(where: { $0.kind == .favourites }) {
            categories[index].count += source.isFavourite(channel) ? 1 : -1
        }
        // Showing Favourites: the row goes (or comes) now, not at the next
        // reload.
        if selectedCategory?.kind == .favourites { Task { await reload() } }
    }

    @ObservationIgnored private var lastFocusNote = Date.distantPast
    @ObservationIgnored private var lastFocusNoteKind = ""
    @ObservationIgnored private var skippedFocusNotes = 0

    /// The crash report's trail, kept off the scrolling path: a held
    /// direction moves focus dozens of times a second, so moves of the same
    /// kind within a quarter second are only counted, and the next note says
    /// how many there were.
    private func noteFocus(_ focus: LiveTVGuideFocus) {
        let now = Date()
        let kind: String
        switch focus {
        case .cell: kind = "cell"
        case .channel: kind = "channel"
        case .category: kind = "category"
        case .toolbar: kind = "toolbar"
        case .hero: kind = "hero"
        }
        if kind == lastFocusNoteKind, now.timeIntervalSince(lastFocusNote) < 0.25 {
            skippedFocusNotes += 1
            return
        }
        let skipped = skippedFocusNotes
        skippedFocusNotes = 0
        lastFocusNote = now
        lastFocusNoteKind = kind
        LiveTVCrashRecorder.note("\(mode == .grid ? "grid" : "groups") focus \(Self.describe(focus))"
                                 + (skipped > 0 ? " (after \(skipped) quick moves)" : ""))
    }

    /// A focus target for the crash report's trail.
    nonisolated static func describe(_ focus: LiveTVGuideFocus) -> String {
        switch focus {
        case .cell(let id): "programme stream \(id.streamID) start \(Int(id.start.timeIntervalSince1970))"
        case .channel(let streamID): "channel \(streamID)"
        case .category(let id): "group \(id)"
        case .toolbar(let name): "toolbar \(name)"
        case .hero(let name): "hero \(name)"
        }
    }

    func status(of programme: LiveTVProgramme) -> LiveTVGuideLayout.Status {
        LiveTVGuideLayout.status(start: programme.start, stop: programme.stop, now: now)
    }
}

/// One row's listings, observed by that row (nil: not loaded yet).
@MainActor
@Observable
final class LiveTVGuideRowListings {
    var programmes: [LiveTVProgramme]?
    init(programmes: [LiveTVProgramme]?) { self.programmes = programmes }
}

/// Whether one row is the hero's, observed by that row.
@MainActor
@Observable
final class LiveTVGuideRowFlag {
    var isOn: Bool
    init(isOn: Bool) { self.isOn = isOn }
}
#endif
