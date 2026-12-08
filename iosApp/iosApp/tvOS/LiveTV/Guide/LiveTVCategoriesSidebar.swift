#if os(tvOS)
import SwiftUI

/// The Categories sidebar: Favourites, All Channels, then the provider's
/// live groups with channel counts. Locked groups show a padlock. The last
/// row opens Live TV Settings.
struct LiveTVCategoriesSidebar: View {
    @Bindable var model: LiveTVGuideModel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    var isActive: Bool
    var onOpenSettings: () -> Void

    private typealias G = LiveTVTokens.Guide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(LiveTVText.categories)
                    .font(.liveTV(16, .bold))
                    .tracking(2.2)
                    .foregroundStyle(LiveTVTokens.Color.white(0.6))
                Spacer()
                Text(LiveTVText.groupCount(model.categories.count))
                    .font(.liveTV(16))
                    .foregroundStyle(LiveTVTokens.Color.white(0.5))
            }
            .padding(.horizontal, 20)
            .frame(height: G.toolbarHeight)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: G.categoryRowGap) {
                    ForEach(model.categories) { category in
                        row(category)
                    }
                    settingsRow
                }
                .padding(.top, 14)
                .padding(.horizontal, 2)
                .padding(.bottom, 140)
            }
            .scrollClipDisabled()
        }
        .frame(width: G.sidebarWidth)
        .focusSection()
        .defaultFocus(focus, model.selectedCategoryID.map(LiveTVGuideFocus.category), priority: .userInitiated)
    }

    private func row(_ category: LiveTVGuideCategory) -> some View {
        let isSelected = model.selectedCategoryID == category.id
        return Button {
            Task {
                if isSelected {
                    model.mode = .grid
                    if let first = model.channels.first, let live = model.liveProgramme(on: first) {
                        model.requestFocus(.cell(LiveTVGuideCellID(streamID: first.streamID, start: live.start)))
                    }
                } else {
                    await model.select(category)
                }
            }
        } label: {
            HStack(spacing: 14) {
                if category.kind == .favourites {
                    Image(systemName: "star.fill").font(.system(size: 18))
                }
                Text(category.name)
                    .font(.liveTV(22, isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if category.isLocked {
                    Image(systemName: "lock").font(.system(size: 18, weight: .semibold))
                } else {
                    Text(verbatim: "\(category.count)")
                        .font(.liveTV(18).monospacedDigit())
                        .opacity(0.55)
                }
            }
            .padding(.horizontal, 20)
            .frame(height: G.categoryRowHeight)
        }
        .buttonStyle(LiveTVCategoryStyle(isSelected: isSelected))
        .focused(focus, equals: .category(category.id))
        .disabled(!isActive)
        .accessibilityLabel(Text(verbatim: category.isLocked ? "\(category.name), \(LiveTVText.locked)" : category.name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var settingsRow: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 14) {
                Image(systemName: "gearshape").font(.system(size: 18, weight: .semibold))
                Text(LiveTVText.settings)
                    .font(.liveTV(22, .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .frame(height: G.categoryRowHeight)
        }
        .buttonStyle(LiveTVCategoryStyle(isSelected: false))
        .focused(focus, equals: .category("★settings"))
        .disabled(!isActive)
    }
}

/// Category row: transparent with 82% white text; focused it turns white
/// with dark text, scales 1.03 and lifts. The selected-but-unfocused row
/// (while the grid has focus the sidebar is hidden, so this is brief) keeps
/// a faint fill.
struct LiveTVCategoryStyle: ButtonStyle {
    var isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, isSelected: isSelected)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? LiveTVTokens.Color.focusForeground : LiveTVTokens.Color.white(0.82))
                .background(
                    RoundedRectangle(cornerRadius: LiveTVTokens.Guide.categoryRowRadius, style: .continuous)
                        .fill(isFocused ? Color.white : (isSelected ? LiveTVTokens.Color.white(0.1) : .clear))
                )
                .scaleEffect(isFocused ? LiveTVTokens.Focus.rowScale : 1)
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 18, y: 16)
                .animation(LiveTVTokens.ease(0.3), value: isFocused)
        }
    }
}
#endif
