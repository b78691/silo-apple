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
        categories = await source.categories()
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
        let window = dayWindow
        let result = await source.programmes(for: needed, from: window.start, to: window.end)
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
        mode = .grid
        if let first = channels.first, let live = liveProgramme(on: first) {
            requestFocus(.cell(LiveTVGuideCellID(streamID: first.streamID, start: live.start)))
        }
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
                    guard !Task.isCancelled else { return }
                    await self?.select(category)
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
