#if os(tvOS)
import SwiftUI

/// The Categories sidebar: Favourites, All Channels, then the provider's
/// live groups with channel counts. Locked groups show a padlock and ask
/// for the parental PIN.
///
/// `Equatable` on its inputs: the guide redraws on every focus move in the
/// grid, and the sidebar (hidden then) only redraws for what it reads.
struct LiveTVCategoriesSidebar: View, Equatable {
    @Bindable var model: LiveTVGuideModel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    var isActive: Bool
    var onLocked: (LiveTVGuideCategory) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.model === b.model && a.isActive == b.isActive
    }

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
            // Letting go of a held Select opens Reorder / Rename, never the group as well.
            guard !LiveTVSelectHoldCatcher.justHeld() else { return }
            if category.isLocked { onLocked(category); return }
            if isSelected {
                model.enterGrid()
            } else {
                Task {
                    await model.select(category)
                    model.enterGrid()
                }
            }
        } label: {
            HStack(spacing: 14) {
                if category.kind == .favourites {
                    Image(systemName: "star.fill").font(.system(size: 18))
                } else if category.kind == .recent {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 18))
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
                .foregroundStyle(isFocused ? Color.liveTVSelectionText : LiveTVTokens.Color.white(0.82))
                .background(
                    RoundedRectangle(cornerRadius: LiveTVTokens.Guide.categoryRowRadius, style: .continuous)
                        .liveTVSelectionFill(isSelected ? LiveTVTheme.shared.surface(0.1) : .clear,
                                             focused: isFocused, shadowOpacity: 0.45, radius: 18, y: 16)
                )
                .scaleEffect(isFocused ? LiveTVTokens.Focus.rowScale : 1)
                .animation(LiveTVTokens.focusSpring, value: isFocused)
        }
    }
}
#endif
