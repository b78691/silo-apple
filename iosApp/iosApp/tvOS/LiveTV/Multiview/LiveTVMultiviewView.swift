#if os(tvOS)
import AetherEngine
import SwiftUI

/// Multiview: up to four live pictures. The white outline marks the one
/// heard (and, once it rests, the one the TV matches). Click a picture for
/// its options, hold Click for full screen, Back to leave.
struct LiveTVMultiviewView: View {
    @Bindable var model: LiveTVMultiviewModel
    /// Opens on the tray (entering from the player or the guide).
    var opensTray: Bool = false
    var onFullScreen: (LiveTVChannel) -> Void
    /// Back: the selected channel plays full screen (nil: nothing to play).
    var onLeave: (LiveTVChannel?) -> Void

    enum Slot: Hashable { case tile(UUID), empty }
    enum Focus: Hashable { case tile(UUID), empty, menu(String) }
    enum TrayTarget: Equatable { case add, replace(UUID) }

    @FocusState private var focus: Focus?
    @State private var trayTarget: TrayTarget?
    @State private var menuTileID: UUID?
    @State private var schedule: [LiveTVProgramme]?
    @State private var labelsVisible = true
    @State private var hintsVisible = true
    @State private var labelsTask: Task<Void, Never>?
    @State private var hintsTask: Task<Void, Never>?
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    /// The picture being moved (Select held on it): arrows swap it.
    @State private var movingID: UUID?
    /// The picture being resized (Change size in its options): arrows change
    /// its size, ten per cent a press.
    @State private var resizingID: UUID?
    /// Save Multiview Set's name card.
    @State private var savingSet = false
    @State private var setName = ""
    @FocusState private var saveFocus: SaveField?
    private enum SaveField: Hashable { case name, save, cancel }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsProvider: Bool { LiveTVAccountStore.shared.accounts.count > 1 }

    var body: some View {
        let frames = Self.frames(for: slots, main: model.mainID.map(Slot.tile), layout: effectiveLayout,
                                 trayOpen: trayTarget != nil, sizing: model.hasCustomSizes ? model.sizing : nil)
        ZStack(alignment: .topLeading) {
            Color.black
            ForEach(model.tiles) { tile in
                let frame = frames[.tile(tile.id)] ?? .zero
                tileView(tile, frame: frame)
            }
            if let frame = frames[.empty] {
                emptySlot(frame: frame)
            }
            if trayTarget != nil {
                LiveTVMultiviewTray(model: model, initialAccountID: trayAccountID, title: trayTitle,
                                    onPick: { pick($0) }, onOpenSet: { openSet($0) },
                                    onSaveSet: model.tiles.isEmpty ? nil : { startSavingSet() })
                    .frame(width: 1920, height: 1080, alignment: .bottom)
                    .transition(.move(edge: .bottom))
            }
            if let id = movingID, let frame = frames[.tile(id)] {
                moveArrows(around: frame, frames: frames)
            }
            if let id = resizingID {
                resizeOverlay(id, frames: frames)
            }
            if savingSet {
                saveSetCard
            }
            if hintsVisible, resizingID == nil, trayTarget == nil, menuTileID == nil, !model.tiles.isEmpty {
                hints
                    .padding(.bottom, 26)
                    .frame(width: 1920, height: 1080, alignment: .bottom)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            if let id = menuTileID, let tile = model.tiles.first(where: { $0.id == id }) {
                menu(for: tile)
                    .position(Self.menuCentre(for: frames[.tile(id)] ?? .zero))
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
            if let notice {
                Text(notice)
                    .font(.liveTV(22, .semibold))
                    .padding(.horizontal, 28)
                    .frame(height: 64)
                    .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.94)))
                    .frame(width: 1920, alignment: .center)
                    .padding(.top, 48)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.88), value: layoutKey)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: [menuTileID, resizingID])
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: notice)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.4), value: hintsVisible)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.4), value: labelsVisible)
        .onChange(of: focus) { _, new in
            if case .tile(let id) = new {
                model.select(id)
                showLabels()
            }
        }
        .onExitCommand {
            if movingID != nil { drop() }
            else if resizingID != nil { endResizing() }
            else if savingSet { endSavingSet() }
            else { back() }
        }
        .onPlayPauseCommand { model.togglePlayPause() }
        .onAppear {
            if opensTray || model.tiles.isEmpty { trayTarget = .add } else { focusSelected() }
            showHints()
            showLabels()
        }
    }

    // MARK: Layout

    private var slots: [Slot] {
        var slots = model.tiles.map { Slot.tile($0.id) }
        if !model.isFull { slots.append(.empty) }
        return slots
    }

    private var effectiveLayout: LiveTVMultiviewModel.Layout {
        model.tiles.count >= 2 ? model.layout : .grid
    }

    private var layoutKey: String {
        "\(trayTarget != nil)|\(effectiveLayout.rawValue)|\(model.mainID?.uuidString ?? "")|\(slots.count)|"
            + model.tiles.map { "\(model.percent($0.id))" }.joined(separator: ",")
    }

    /// Where each picture goes on the 1920×1080 screen.
    ///
    /// Grid: two side by side, three or four in a 2×2. Focus: the main
    /// picture large on the left, the others stacked on the right. With the
    /// tray up, every picture in a strip above it. `sizing`: the viewer
    /// changed the pictures' sizes, so they go where those fit.
    static func frames(for slots: [Slot], main: Slot?, layout: LiveTVMultiviewModel.Layout,
                       trayOpen: Bool, sizing: LiveTVMultiviewSizing? = nil) -> [Slot: CGRect] {
        var frames: [Slot: CGRect] = [:]
        guard !slots.isEmpty else { return frames }
        if trayOpen {
            let w: CGFloat = 420, h = w * 9 / 16, gap: CGFloat = 32
            let total = CGFloat(slots.count) * w + CGFloat(slots.count - 1) * gap
            let x0 = (1920 - total) / 2, y = (1080 - 470 - h) / 2
            for (i, slot) in slots.enumerated() {
                frames[slot] = CGRect(x: x0 + CGFloat(i) * (w + gap), y: y, width: w, height: h)
            }
            return frames
        }
        if let sizing {
            let sized = sizing.frames()
            if sized.count == slots.count { return Dictionary(uniqueKeysWithValues: zip(slots, sized)) }
        }
        if layout == .focus, slots.count >= 2 {
            let mainSlot = main.flatMap { slots.contains($0) ? $0 : nil } ?? slots[0]
            frames[mainSlot] = CGRect(x: 40, y: 153, width: 1376, height: 774)
            let others = slots.filter { $0 != mainSlot }
            let w: CGFloat = 440, h = w * 9 / 16, gap: CGFloat = 24
            let total = CGFloat(others.count) * h + CGFloat(others.count - 1) * gap
            let y0 = (1080 - total) / 2
            for (i, slot) in others.enumerated() {
                frames[slot] = CGRect(x: 1440, y: y0 + CGFloat(i) * (h + gap), width: w, height: h)
            }
            return frames
        }
        switch slots.count {
        case 1:
            frames[slots[0]] = CGRect(x: 480, y: 270, width: 960, height: 540)
        case 2:
            let w: CGFloat = 908, h = w * 9 / 16
            let y = (1080 - h) / 2
            frames[slots[0]] = CGRect(x: 40, y: y, width: w, height: h)
            frames[slots[1]] = CGRect(x: 972, y: y, width: w, height: h)
        default:
            let gap: CGFloat = 24, h: CGFloat = (1080 - 80 - gap) / 2, w = h * 16 / 9
            let x0 = (1920 - (2 * w + gap)) / 2
            for (i, slot) in slots.prefix(4).enumerated() {
                frames[slot] = CGRect(x: x0 + CGFloat(i % 2) * (w + gap), y: 40 + CGFloat(i / 2) * (h + gap),
                                      width: w, height: h)
            }
        }
        return frames
    }

    /// The options menu sits over its picture, kept on screen (it is up to
    /// about 740 pt tall).
    static func menuCentre(for frame: CGRect) -> CGPoint {
        CGPoint(x: min(max(frame.midX, 320), 1600), y: min(max(frame.midY, 390), 690))
    }

    // MARK: Pictures

    private func tileView(_ tile: LiveTVMultiviewTile, frame: CGRect) -> some View {
        let selected = tile.id == model.selectedID
        let compact = trayTarget != nil || frame.width < 600
        let moving = movingID == tile.id
        let resizing = resizingID == tile.id
        // The picture being moved or resized, if any.
        let held = movingID ?? resizingID
        return LiveTVMultiviewTileView(tile: tile, isSelected: selected || trayTarget == .replace(tile.id),
                                       showsLabels: labelsVisible || trayTarget != nil, compact: compact,
                                       showsProvider: showsProvider)
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            // While one picture moves (or changes size) it is the only one
            // focus can be on, so every arrow comes here.
            .focusable(trayTarget == nil && menuTileID == nil && !savingSet && (held == nil || held == tile.id))
            .focusEffectDisabled()
            .focused($focus, equals: .tile(tile.id))
            .onTapGesture {
                if moving { drop() } else if resizing { endResizing() } else { openMenu(tile) }
            }
            .onLongPressGesture(minimumDuration: 0.6) { startMoving(tile) }
            .modifier(LiveTVMoveHandler(isOn: moving || resizing) { direction in
                if resizing { resize(tile, direction) } else { move(tile, direction, frames: currentFrames) }
            })
            .scaleEffect(moving ? 1.04 : 1)
            .shadow(color: .black.opacity(moving ? 0.7 : 0), radius: 40, y: 30)
            .zIndex(moving ? 3 : 0)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityLabel(Text(verbatim: "\(tile.channel.number) \(tile.channel.name)"))
    }

    private func emptySlot(frame: CGRect) -> some View {
        let isFocused = focus == .empty
        let targeted = trayTarget == .add
        return VStack(spacing: 12) {
            Image(systemName: "plus").font(.system(size: frame.width < 600 ? 34 : 54, weight: .light))
            Text(targeted ? LiveTVText.string("livetv.mv.adding", "Adding a channel")
                 : LiveTVText.string("livetv.mv.add", "Add channel"))
                .font(.liveTV(frame.width < 600 ? 20 : 26, .semibold))
        }
        .frame(width: frame.width, height: frame.height)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(LiveTVTokens.Color.white(isFocused || targeted ? 0.12 : 0.03)))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isFocused || targeted ? Color.white : LiveTVTokens.Color.white(0.35),
                              style: StrokeStyle(lineWidth: isFocused || targeted ? 5 : 3,
                                                 dash: isFocused || targeted ? [] : [14, 10]))
        )
        .foregroundStyle(LiveTVTokens.Color.white(isFocused || targeted ? 1 : 0.8))
        .contentShape(Rectangle())
        .focusable(trayTarget == nil && menuTileID == nil && movingID == nil && resizingID == nil && !savingSet)
        .focusEffectDisabled()
        .focused($focus, equals: .empty)
        .onTapGesture { openTray(.add) }
        .position(x: frame.midX, y: frame.midY)
        .animation(LiveTVTokens.focusSpring, value: isFocused)
    }

    private var hints: some View {
        HStack(spacing: 34) {
            hint(LiveTVText.string("livetv.mv.hintMove", "Move"), LiveTVText.string("livetv.mv.hintMoveText", "switch picture & sound"))
            hint(LiveTVText.string("livetv.mv.hintClick", "Click"), LiveTVText.string("livetv.mv.hintClickText", "options"))
            hint(LiveTVText.string("livetv.mv.hintHold", "Hold Click"), LiveTVText.string("livetv.mv.hintHoldMove", "move picture"))
            hint(LiveTVText.string("livetv.mv.hintBack", "Back"), LiveTVText.string("livetv.mv.hintBackText", "leave Multiview"))
        }
        .font(.liveTV(20, .medium))
        .padding(.horizontal, 34)
        .frame(height: 58)
        .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.88)))
        .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text(key).fontWeight(.bold)
            Text(text).foregroundStyle(LiveTVTokens.Color.white(0.78))
        }
    }

    // MARK: Menu

    private func menu(for tile: LiveTVMultiviewTile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let schedule {
                Text(LiveTVChannelStyle.displayName(tile.channel.name))
                    .font(.liveTV(24, .bold)).padding(.horizontal, 22).padding(.vertical, 10)
                if schedule.isEmpty {
                    Text(LiveTVText.noDescription).font(.liveTV(20)).opacity(0.6).padding(.horizontal, 22)
                }
                ForEach(schedule.prefix(6), id: \.start) { p in
                    HStack(spacing: 16) {
                        Text(verbatim: LiveTVGuideFormat.clock(p.start))
                            .font(.liveTV(20, .semibold).monospacedDigit()).opacity(0.7)
                        Text(p.title).font(.liveTV(21, .medium)).lineLimit(1)
                    }
                    .padding(.horizontal, 22).frame(height: 48)
                }
                menuRow("chevron.left", LiveTVText.string("livetv.mv.backToOptions", "Back"), id: "scheduleBack") {
                    self.schedule = nil
                    focus = .menu("schedule")
                }
            } else {
                menuRow("arrow.up.left.and.arrow.down.right", LiveTVText.string("livetv.mv.fullScreen", "Full screen"),
                        id: "full") { fullScreen(tile) }
                menuRow("arrow.left.arrow.right", LiveTVText.string("livetv.mv.change", "Change channel"), id: "change") {
                    menuTileID = nil
                    openTray(.replace(tile.id))
                }
                if model.tiles.count > 1, !(effectiveLayout == .focus && model.mainID == tile.id) {
                    menuRow("rectangle.inset.filled", LiveTVText.string("livetv.mv.makeMain", "Make this the big picture"),
                            id: "main") {
                        model.makeMain(tile)
                        closeMenu()
                    }
                }
                if model.tiles.count > 1 {
                    menuRow("plus.magnifyingglass",
                            LiveTVText.string("livetv.mv.size", "Change size (\(model.percent(tile.id))%)"), id: "size") {
                        startResizing(tile)
                    }
                    if model.hasCustomSizes {
                        menuRow("arrow.counterclockwise", LiveTVText.string("livetv.mv.sizeReset", "Reset sizes"),
                                id: "sizeReset") {
                            model.resetSizes()
                            closeMenu()
                        }
                    }
                }
                menuRow("list.bullet", LiveTVText.string("livetv.mv.whatsOn", "What's on"), id: "schedule") {
                    Task { await loadSchedule(tile) }
                }
                if model.tiles.count > 1 {
                    divider
                    Text(LiveTVText.string("livetv.mv.layout", "LAYOUT"))
                        .font(.liveTV(15, .semibold)).tracking(1.6).opacity(0.5)
                        .padding(.horizontal, 22).padding(.top, 4)
                    HStack(spacing: 14) {
                        layoutButton(.focus)
                        layoutButton(.grid)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
                menuRow("square.and.arrow.down", LiveTVText.string("livetv.mv.saveSet", "Save Multiview Set"), id: "saveSet") {
                    closeMenu()
                    startSavingSet()
                }
                divider
                menuRow("xmark", LiveTVText.string("livetv.mv.remove", "Remove from Multiview"), id: "remove",
                        destructive: true) {
                    remove(tile)
                }
            }
        }
        .padding(16)
        .frame(width: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 40)
        .focusSection()
    }

    private var divider: some View {
        Rectangle().fill(LiveTVTokens.Color.white(0.1)).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func menuRow(_ symbol: String, _ title: String, id: String, destructive: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 28)
                Text(title).font(.liveTV(23, .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(destructive ? LiveTVTokens.Color.destructiveText : .white)
            .padding(.horizontal, 22)
            .frame(height: 66)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false, themed: false))
        .focused($focus, equals: .menu(id))
    }

    private func layoutButton(_ layout: LiveTVMultiviewModel.Layout) -> some View {
        let selected = effectiveLayout == layout
        return Button {
            // The layout already showing: back to its own sizes.
            model.resetSizes()
            model.layout = layout
            closeMenu()
        } label: {
            LiveTVMultiviewLayoutIcon(layout: layout)
                .frame(width: 96, height: 60)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(selected ? 0.22 : 0.06),
                                      foreground: .white, cornerRadius: 12, themed: false))
        .focused($focus, equals: .menu("layout-" + layout.rawValue))
        .accessibilityLabel(Text(layout == .grid ? LiveTVText.string("livetv.mv.layoutGrid", "Grid")
                                 : LiveTVText.string("livetv.mv.layoutFocus", "One big picture")))
    }

    // MARK: Moving a picture

    private var currentFrames: [Slot: CGRect] {
        Self.frames(for: slots, main: model.mainID.map(Slot.tile), layout: effectiveLayout, trayOpen: trayTarget != nil,
                    sizing: model.hasCustomSizes ? model.sizing : nil)
    }

    private func startMoving(_ tile: LiveTVMultiviewTile) {
        guard model.tiles.count > 1, trayTarget == nil, menuTileID == nil, resizingID == nil else { return }
        menuTileID = nil
        movingID = tile.id
        model.select(tile.id)
        // The picture takes the arrows from here on; keep focus on it.
        Task { @MainActor in
            await Task.yield()
            focus = .tile(tile.id)
        }
        flash(LiveTVText.string("livetv.mv.moving", "Moving \(LiveTVChannelStyle.displayName(tile.channel.name)) · arrows to swap · Select to drop"))
    }

    private func drop() {
        movingID = nil
        notice = nil
        focusSelected()
    }

    /// The picture whose centre is nearest in `direction`, if any.
    static func neighbour(of id: UUID, _ direction: MoveCommandDirection, frames: [Slot: CGRect], tiles: [UUID]) -> UUID? {
        guard let from = frames[.tile(id)] else { return nil }
        let candidates = tiles.filter { $0 != id }.compactMap { other -> (UUID, CGFloat)? in
            guard let frame = frames[.tile(other)] else { return nil }
            let dx = frame.midX - from.midX, dy = frame.midY - from.midY
            let inDirection: Bool
            switch direction {
            case .left: inDirection = dx < -1 && abs(dy) <= abs(dx) + from.height / 2
            case .right: inDirection = dx > 1 && abs(dy) <= abs(dx) + from.height / 2
            case .up: inDirection = dy < -1 && abs(dx) <= abs(dy) + from.width / 2
            case .down: inDirection = dy > 1 && abs(dx) <= abs(dy) + from.width / 2
            @unknown default: inDirection = false
            }
            return inDirection ? (other, dx * dx + dy * dy) : nil
        }
        return candidates.min { $0.1 < $1.1 }?.0
    }

    private func move(_ tile: LiveTVMultiviewTile, _ direction: MoveCommandDirection, frames: [Slot: CGRect]) {
        guard let other = Self.neighbour(of: tile.id, direction, frames: frames, tiles: model.tiles.map(\.id)) else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86)) {
            model.swap(tile.id, other)
        }
    }

    /// Arrows on the moving picture's sides where it can go.
    private func moveArrows(around frame: CGRect, frames: [Slot: CGRect]) -> some View {
        let ids = model.tiles.map(\.id)
        let id = movingID ?? UUID()
        let arrows: [(MoveCommandDirection, String, CGPoint)] = [
            (.left, "chevron.left", CGPoint(x: frame.minX, y: frame.midY)),
            (.right, "chevron.right", CGPoint(x: frame.maxX, y: frame.midY)),
            (.up, "chevron.up", CGPoint(x: frame.midX, y: frame.minY)),
            (.down, "chevron.down", CGPoint(x: frame.midX, y: frame.maxY)),
        ]
        return ZStack {
            ForEach(arrows.filter { Self.neighbour(of: id, $0.0, frames: frames, tiles: ids) != nil }, id: \.1) { arrow in
                Image(systemName: arrow.1)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Color(red: 11 / 255, green: 13 / 255, blue: 16 / 255))
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(Color.white.opacity(0.92)))
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
                    .position(arrow.2)
            }
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
        .zIndex(5)
    }

    // MARK: Resizing a picture

    private func startResizing(_ tile: LiveTVMultiviewTile) {
        guard model.tiles.count > 1 else { return }
        menuTileID = nil
        schedule = nil
        resizingID = tile.id
        model.select(tile.id)
        // The picture takes the arrows from here on; keep focus on it.
        Task { @MainActor in
            await Task.yield()
            focus = .tile(tile.id)
        }
    }

    private func endResizing() {
        resizingID = nil
        focusSelected()
    }

    private func resize(_ tile: LiveTVMultiviewTile, _ direction: MoveCommandDirection) {
        switch direction {
        case .right, .up: model.resize(tile.id, bigger: true)
        case .left, .down: model.resize(tile.id, bigger: false)
        @unknown default: break
        }
    }

    /// Every picture's size while one is being changed; the one changing has
    /// − and +, dimmed when it can't go further.
    private func resizeOverlay(_ id: UUID, frames: [Slot: CGRect]) -> some View {
        ZStack {
            resizeHints
                .padding(.bottom, 26)
                .frame(width: 1920, height: 1080, alignment: .bottom)
            ForEach(model.tiles) { tile in
                let changing = tile.id == id
                let frame = frames[.tile(tile.id)] ?? .zero
                HStack(spacing: 22) {
                    if changing {
                        Image(systemName: "minus").opacity(model.canResize(id, bigger: false) ? 1 : 0.3)
                    }
                    Text(verbatim: "\(model.percent(tile.id))%")
                        .font(.liveTV(changing ? 46 : 24, .bold).monospacedDigit())
                        .contentTransition(.numericText())
                    if changing {
                        Image(systemName: "plus").opacity(model.canResize(id, bigger: true) ? 1 : 0.3)
                    }
                }
                .font(.system(size: 28, weight: .bold))
                .padding(.horizontal, changing ? 34 : 20)
                .frame(height: changing ? 92 : 52)
                .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.86)))
                .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(changing ? 0.3 : 0.12), lineWidth: 1))
                .position(x: frame.midX, y: frame.midY)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(tile.channel.name), \(model.percent(tile.id))%"))
            }
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
        .transition(.opacity)
        .zIndex(4)
    }

    private var resizeHints: some View {
        HStack(spacing: 34) {
            hint(LiveTVText.string("livetv.mv.hintRight", "Right"), LiveTVText.string("livetv.mv.hintBigger", "10% bigger"))
            hint(LiveTVText.string("livetv.mv.hintLeft", "Left"), LiveTVText.string("livetv.mv.hintSmaller", "10% smaller"))
            hint(LiveTVText.string("livetv.mv.hintClick", "Click"), LiveTVText.string("livetv.mv.hintDone", "done"))
        }
        .font(.liveTV(20, .medium))
        .padding(.horizontal, 34)
        .frame(height: 58)
        .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.88)))
        .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
    }

    // MARK: Saved sets

    private func startSavingSet() {
        trayTarget = nil
        setName = ""
        savingSet = true
        Task { @MainActor in
            await Task.yield()
            saveFocus = .name
        }
    }

    private func endSavingSet() {
        savingSet = false
        focusSelected()
    }

    private var saveSetCard: some View {
        let count = model.tiles.count
        let sound = model.selected.map { LiveTVChannelStyle.displayName($0.channel.name) } ?? ""
        return ZStack {
            LiveTVEditScrim()
            VStack(alignment: .leading, spacing: 14) {
                LiveTVEditHeader(title: LiveTVText.string("livetv.mv.saveSet", "Save Multiview Set"),
                                 subtitle: LiveTVText.string("livetv.mv.saveSetSub", "\(count) channels · sound from \(sound)"))
                TextField(LiveTVText.string("livetv.mv.setPrompt", "Saturday football"), text: $setName)
                    .font(.liveTV(24))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { saveFocus = .save }
                    .focused($saveFocus, equals: .name)
                    .frame(width: 540)
                HStack(spacing: 12) {
                    LiveTVEditButton(title: LiveTVText.string("livetv.entry.save", "Save"), kind: .primary,
                                     focus: $saveFocus, field: SaveField.save) { saveSet() }
                    LiveTVEditButton(title: LiveTVText.string("livetv.entry.cancel", "Cancel"),
                                     focus: $saveFocus, field: SaveField.cancel) { endSavingSet() }
                }
                .focusSection()
            }
            .frame(width: 540, alignment: .leading)
            .liveTVEditCard()
        }
        .frame(width: 1920, height: 1080)
        .zIndex(10)
    }

    private func saveSet() {
        let trimmed = setName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? LiveTVText.string("livetv.mv.setDefaultName", "My set") : String(trimmed.prefix(40))
        LiveTVSettings.shared.multiviewSets.append(model.currentSet(named: name))
        endSavingSet()
        flash(LiveTVText.string("livetv.mv.setSaved", "Saved “\(name)”"))
    }

    /// A saved set replaces the pictures (its channels from the cache).
    private func openSet(_ set: LiveTVMultiviewSet) {
        if let refusal = model.setRefusal(set) { return flash(refusal) }
        Task {
            var channels: [LiveTVChannel] = []
            for (accountID, refs) in Dictionary(grouping: set.channels, by: \.accountID) {
                channels += (try? await LiveTVStore.shared.channels(accountID: accountID, streamIDs: refs.map(\.streamID))) ?? []
            }
            let missed = model.open(set, channels: channels)
            closeTray()
            if missed > 0 {
                flash(LiveTVText.string("livetv.mv.setMissed", "\(missed) of the set's channels couldn't be opened."))
            }
            if model.tiles.isEmpty { onLeave(nil) }
        }
    }

    // MARK: Actions

    private var trayAccountID: String? {
        if case .replace(let id) = trayTarget, let tile = model.tiles.first(where: { $0.id == id }) {
            return tile.channel.accountID
        }
        return model.selected?.channel.accountID
    }

    private var trayTitle: String {
        if case .replace = trayTarget { return LiveTVText.string("livetv.mv.changeTitle", "Change channel") }
        return LiveTVText.string("livetv.mv.addTitle", "Add a channel")
    }

    private func openTray(_ target: TrayTarget) {
        trayTarget = target
    }

    private func closeTray() {
        trayTarget = nil
        focusSelected()
        showHints()
    }

    private func pick(_ channel: LiveTVChannel) {
        switch trayTarget {
        case .replace(let id):
            guard let tile = model.tiles.first(where: { $0.id == id }) else { return closeTray() }
            if let refusal = model.refusal(for: channel, replacing: tile) { return show(refusal) }
            model.replace(tile, with: channel)
            model.select(tile.id)
        case .add, nil:
            if let refusal = model.refusal(for: channel) { return show(refusal) }
            guard let tile = model.add(channel) else {
                return flash(LiveTVText.string("livetv.player.failed", "This channel can't be played right now."))
            }
            model.select(tile.id)
        }
        closeTray()
    }

    private func openMenu(_ tile: LiveTVMultiviewTile) {
        schedule = nil
        menuTileID = tile.id
        Task { @MainActor in
            await Task.yield()
            focus = .menu("full")
        }
    }

    private func closeMenu() {
        menuTileID = nil
        schedule = nil
        focusSelected()
    }

    private func loadSchedule(_ tile: LiveTVMultiviewTile) async {
        let channel = tile.channel
        let now = Date()
        let list = (try? await LiveTVStore.shared.programmes(
            accountID: channel.accountID, channelKeys: [channel.guideKey],
            from: now.addingTimeInterval(-6 * 3600), to: now.addingTimeInterval(12 * 3600)
        ))?[channel.guideKey] ?? []
        guard menuTileID == tile.id else { return }
        schedule = list.filter { $0.stop > now }
        focus = .menu("scheduleBack")
    }

    private func fullScreen(_ tile: LiveTVMultiviewTile) {
        model.select(tile.id)
        menuTileID = nil
        schedule = nil
        onFullScreen(tile.channel)
    }

    private func remove(_ tile: LiveTVMultiviewTile) {
        closeMenu()
        guard model.tiles.count > 1 else {
            // The last picture: Multiview has nothing left to show.
            return onLeave(nil)
        }
        model.remove(tile)
        focusSelected()
    }

    private func back() {
        if menuTileID != nil {
            if schedule != nil { schedule = nil; focus = .menu("schedule") } else { closeMenu() }
        } else if trayTarget != nil, !model.tiles.isEmpty {
            closeTray()
        } else {
            onLeave(model.selected?.channel)
        }
    }

    private func focusSelected() {
        Task { @MainActor in
            await Task.yield()
            if let id = model.selectedID { focus = .tile(id) } else if !model.isFull { focus = .empty }
        }
    }

    private func show(_ refusal: LiveTVMultiviewModel.Refusal) {
        switch refusal {
        case .full:
            flash(LiveTVText.string("livetv.mv.full", "Multiview shows up to 4 channels."))
        case .alreadyShown:
            flash(LiveTVText.string("livetv.mv.already", "That channel is already on screen."))
        case .providerFull(let name):
            flash(LiveTVText.string("livetv.mv.providerFull", "\(name) has no free connections."))
        case .tooManyUHD:
            flash(LiveTVText.string("livetv.mv.uhd", "Two 4K channels at once is the most Multiview plays smoothly."))
        }
    }

    private func flash(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    /// Picture labels show after a move and fade after a few seconds, so
    /// nothing redraws over the video while you watch.
    private func showLabels() {
        labelsTask?.cancel()
        model.refreshEndedProgrammes()
        labelsVisible = true
        labelsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            labelsVisible = false
        }
    }

    private func showHints() {
        hintsTask?.cancel()
        hintsVisible = true
        hintsTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            hintsVisible = false
        }
    }
}

/// One picture: the channel's colour until the first frame, the video, and
/// its labels (fading), with the white outline when selected.
struct LiveTVMultiviewTileView: View {
    let tile: LiveTVMultiviewTile
    var isSelected: Bool
    var showsLabels: Bool
    var compact: Bool
    var showsProvider: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [LiveTVChannelStyle.tint(for: tile.channel), Color(liveTVHex: "#0b1016")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(LiveTVChannelStyle.mono(for: tile.channel))
                .font(.liveTV(compact ? 70 : 120, .heavy))
                .foregroundStyle(LiveTVTokens.Color.white(0.12))
                .lineLimit(1).minimumScaleFactor(0.4)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            AetherPlayerSurface(engine: tile.engine)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(tile.isPlaying ? 1 : 0)
                .animation(LiveTVTokens.crossfade, value: tile.isPlaying)
            if let failure = tile.failure {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 30))
                        .foregroundStyle(LiveTVTokens.Color.warning)
                    Text(failure).font(.liveTV(20, .medium)).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !tile.isPlaying {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            labels.opacity(showsLabels ? 1 : 0)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white, lineWidth: isSelected ? 6 : 0)
        )
        // Shadow from a plain shape behind, not from the video (which would
        // redraw it every frame), and only under the selected picture.
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black)
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 24)
                    .transition(.opacity)
            }
        }
        .animation(LiveTVTokens.focusSpring, value: isSelected)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if !compact { LiveTVStatusPill(kind: .live, height: 30, fontSize: 15, dotSize: 7) }
                Text(verbatim: "\(tile.channel.number)")
                    .font(.liveTV(compact ? 16 : 17, .semibold)).foregroundStyle(LiveTVTokens.Color.white(0.75))
                LiveTVScrollingText(text: LiveTVChannelStyle.displayName(tile.channel.name),
                                    font: .liveTV(compact ? 18 : 22, .bold), isActive: isSelected)
                Spacer(minLength: 8)
                if showsProvider, !compact {
                    Text(accountName)
                        .font(.liveTV(14, .semibold))
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.5)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LiveTVTokens.Color.white(0.18), lineWidth: 1))
                }
                if isSelected, !compact {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.black.opacity(0.55)))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 40)
            .background(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
            if !compact, let programme = tile.programme {
                VStack(alignment: .leading, spacing: 10) {
                    Text(programme.title).font(.liveTV(26, .bold)).lineLimit(1)
                    LiveTVProgressBar(
                        fraction: LiveTVGuideLayout.progress(start: programme.start, stop: programme.stop, now: Date()),
                        height: 5, track: LiveTVTokens.Color.white(0.22)
                    )
                }
                .padding(.horizontal, 24)
                .padding(.top, 50)
                .padding(.bottom, 22)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
            }
        }
        .allowsHitTesting(false)
    }

    private var accountName: String {
        LiveTVAccountStore.shared.accounts.first { $0.id == tile.channel.accountID }?.name ?? ""
    }
}

/// The small layout pictures in the options menu.
struct LiveTVMultiviewLayoutIcon: View {
    let layout: LiveTVMultiviewModel.Layout

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        Group {
            switch layout {
            case .focus:
                HStack(spacing: 4) {
                    shape.frame(width: 52)
                    VStack(spacing: 4) { shape; shape; shape }
                }
            case .grid:
                VStack(spacing: 4) {
                    HStack(spacing: 4) { shape; shape }
                    HStack(spacing: 4) { shape; shape }
                }
            }
        }
        .foregroundStyle(LiveTVTokens.Color.white(0.55))
        .padding(8)
    }
}
#endif
#if os(tvOS)
/// Arrow presses go to `action` only while `isOn` (a picture being moved);
/// otherwise the focus engine moves between pictures as usual.
struct LiveTVMoveHandler: ViewModifier {
    var isOn: Bool
    var action: (MoveCommandDirection) -> Void

    func body(content: Content) -> some View {
        if isOn { content.onMoveCommand(perform: action) } else { content }
    }
}
#endif
