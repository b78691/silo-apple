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
    private(set) var isLoading = true
    /// Listings for loaded rows, keyed by guide key, covering `loadedDay`.
    private(set) var listings: [String: [LiveTVProgramme]] = [:]
    private var requestedKeys: Set<String> = []
    /// Locked groups opened with the PIN this session.
    private var unlockedCategoryIDs: Set<String> = []
    private var pendingRows: [LiveTVChannel] = []
    private var flushScheduled = false
    @ObservationIgnored private var pendingSelection: Task<Void, Never>?

    var mode: Mode = .sidebar
    /// The programme the hero describes, set as focus moves over cells.
    private(set) var heroChannel: LiveTVChannel?
    private(set) var heroProgramme: LiveTVProgramme?
    /// Days from today the guide shows (0 = today).
    private(set) var dayOffset = 0
    private(set) var now: Date
    /// Horizontal scroll of the programme track, in points from `layout.origin`.
    var scrollX: CGFloat = 0
    private(set) var layout: LiveTVGuideLayout
    /// Bumped to ask the view to move focus (Jump to Now, entering the grid).
    private(set) var focusRequest: LiveTVGuideFocusRequest?

    init(source: LiveTVGuideSource, clock: @escaping () -> Date = { Date() }) {
        self.source = source
        self.clock = clock
        let now = clock()
        self.now = now
        layout = LiveTVGuideLayout(origin: LiveTVGuideLayout.origin(for: now))
    }

    var selectedCategory: LiveTVGuideCategory? {
        categories.first { $0.id == selectedCategoryID }
    }

    /// The day window the rows load: the whole day around the origin.
    private var dayWindow: DateInterval {
        DateInterval(start: layout.origin.addingTimeInterval(-6 * 3600), duration: 30 * 3600)
    }

    // MARK: Loading

    func load(preferredCategoryID: String? = nil) async {
        isLoading = true
        categories = withUnlocks(await source.categories())
        let preferred = preferredCategoryID ?? LiveTVSettings.shared.defaults.string(forKey: "livetv.lastCategory")
        let initial = categories.first { $0.id == preferred && !$0.isLocked }
            ?? categories.first { if case .provider = $0.kind { return !$0.isLocked && $0.count > 0 } else { return false } }
            ?? categories.first { $0.kind == .all }
        await select(initial)
        isLoading = false
    }

    func select(_ category: LiveTVGuideCategory?) async {
        guard let category, !category.isLocked else { return }
        selectedCategoryID = category.id
        LiveTVSettings.shared.defaults.set(category.id, forKey: "livetv.lastCategory")
        let loaded = await source.channels(in: category)
        // A later selection may have replaced this one while it loaded.
        guard selectedCategoryID == category.id else { return }
        channels = loaded
        listings = [:]
        requestedKeys = []
        scrollX = 0
        await loadRows(Array(loaded.prefix(12)))
        updateHeroToFirstLive()
    }

    /// Re-reads the cache after a sync changed it (new channels, or a new
    /// guide), keeping the category, scroll position, day, hero and focus.
    /// The new rows' listings are read before anything on screen changes,
    /// so rows never flash empty and the focused cell survives.
    func reload() async {
        let newCategories = withUnlocks(await source.categories())
        guard let current = selectedCategoryID.flatMap({ id in newCategories.first { $0.id == id && !$0.isLocked } })
        else {
            // The selected group is gone (or now locked): start over.
            await load()
            return
        }
        let origin = layout.origin
        let loaded = await source.channels(in: current)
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
        channels = loaded
        listings = fresh
        requestedKeys.formUnion(fresh.keys)
        refreshHero()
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

    /// A row scrolled into view: load its listings (batched with neighbours).
    func rowAppeared(_ channel: LiveTVChannel) {
        guard !requestedKeys.contains(channel.guideKey) else { return }
        requestedKeys.insert(channel.guideKey)
        pendingRows.append(channel)
        guard !flushScheduled else { return }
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
        for channel in needed { listings[channel.guideKey] = result[channel.guideKey] ?? [] }
    }

    func programmes(for channel: LiveTVChannel) -> [LiveTVProgramme] {
        listings[channel.guideKey] ?? []
    }

    func isLoaded(_ channel: LiveTVChannel) -> Bool { listings[channel.guideKey] != nil }

    // MARK: Time

    func tick() {
        now = clock()
    }

    func shiftDay(by delta: Int) async {
        await setDay(dayOffset + delta)
    }

    func setDay(_ requested: Int) async {
        let next = min(max(requested, -1), 6)
        guard next != dayOffset else { return }
        dayOffset = next
        let base = LiveTVGuideLayout.origin(for: clock())
        layout = LiveTVGuideLayout(origin: base.addingTimeInterval(TimeInterval(next) * 86_400))
        scrollX = 0
        listings = [:]
        requestedKeys = []
        await loadRows(Array(channels.prefix(12)))
    }

    func jumpToNow() async {
        await setDay(0)
        scrollX = 0
        enterGrid()
    }

    /// Moves focus into the grid, on the first row's current programme.
    /// Does nothing on an empty group (there would be nothing to focus).
    func enterGrid() {
        guard let first = channels.first else { return }
        mode = .grid
        requestFocus(.cell(entryCell(on: first)))
    }

    /// The cell to land on in a row: the programme airing now, else the next
    /// one, else the first drawn; the row's placeholder when it has none.
    func entryCell(on channel: LiveTVChannel) -> LiveTVGuideCellID {
        let drawn = programmes(for: channel).filter { $0.stop > layout.origin }
        let target = drawn.first { $0.isAiring(at: now) } ?? drawn.first { $0.start >= now } ?? drawn.first
        return LiveTVGuideCellID(streamID: channel.streamID, start: target?.start ?? layout.origin)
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
        switch focus {
        case .cell(let id):
            mode = .grid
            guard let channel = channels.first(where: { $0.streamID == id.streamID }) else { return }
            heroChannel = channel
            heroProgramme = programmes(for: channel).first { $0.start == id.start }
                ?? programmes(for: channel).first { $0.start <= id.start && id.start < $0.stop }
            scrollToShow(heroProgramme)
        case .channel:
            // Left from the first column: the sidebar comes back.
            mode = .sidebar
            if let id = selectedCategoryID { requestFocus(.category(id)) }
        case .category(let id):
            mode = .sidebar
            // Browsing categories previews them in the guide behind (local
            // reads only), after a short pause so fast scrolling stays light.
            if id != selectedCategoryID, let category = categories.first(where: { $0.id == id }), !category.isLocked {
                pendingSelection?.cancel()
                pendingSelection = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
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
    }

    /// Keeps the focused cell inside the visible part of the track.
    func scrollToShow(_ programme: LiveTVProgramme?, viewport: CGFloat = 1920 - 88 - 314) {
        guard let programme, let cell = layout.cell(start: programme.start, stop: programme.stop) else { return }
        let target = LiveTVGuideLayout.scroll(toShow: cell.x, width: cell.width, viewport: viewport, current: scrollX)
        if target != scrollX { scrollX = target }
    }

    /// Bumped on every favourite change so views reading it redraw.
    private(set) var favouriteRevision = 0

    func isFavourite(_ channel: LiveTVChannel) -> Bool {
        _ = favouriteRevision
        return source.isFavourite(channel)
    }

    func toggleFavourite(_ channel: LiveTVChannel) {
        source.setFavourite(channel, !source.isFavourite(channel))
        favouriteRevision += 1
        if let index = categories.firstIndex(where: { $0.kind == .favourites }) {
            categories[index].count += source.isFavourite(channel) ? 1 : -1
        }
    }

    func status(of programme: LiveTVProgramme) -> LiveTVGuideLayout.Status {
        LiveTVGuideLayout.status(start: programme.start, stop: programme.stop, now: now)
    }
}
#endif
