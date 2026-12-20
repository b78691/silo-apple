#if os(tvOS)
import AetherEngine
import SwiftUI

/// What the playing stream carries, shown as pills under the programme
/// title: its resolution tier, HDR, its frame rate rounded up to the
/// nearest 10, and its audio layout (Stereo, 5.1, 7.1).
struct LiveStreamBadges: Equatable {
    enum Resolution: String, Equatable { case sd = "SD", hd = "HD", fhd = "FHD", uhd = "UHD" }
    enum AudioLayout: String, Equatable { case stereo = "STEREO", surround51 = "5.1", surround71 = "7.1" }

    var resolution: Resolution?
    var isHDR = false
    /// Whole frames per second (29.97 → 30, 59.94 → 60, 25 → 25, 23.976 → 24).
    var fps: Int?
    /// The playing audio track's layout; nil for mono or unknown.
    var audio: AudioLayout?

    var isEmpty: Bool { resolution == nil && !isHDR && fps == nil && audio == nil }

    init(resolution: Resolution? = nil, isHDR: Bool = false, fps: Int? = nil, audio: AudioLayout? = nil) {
        self.resolution = resolution
        self.isHDR = isHDR
        self.fps = fps
        self.audio = audio
    }

    init(width: Int, height: Int, format: VideoFormat, frameRate: Double?, audioChannels: Int? = nil) {
        resolution = Self.resolution(width: width, height: height)
        isHDR = format != .sdr
        fps = frameRate.flatMap(Self.roundedFPS)
        audio = audioChannels.flatMap(Self.audioLayout)
    }

    /// 2 → Stereo, 6 → 5.1, 8 → 7.1. Mono, unknown (0) and other counts show
    /// no pill rather than a guess.
    nonisolated static func audioLayout(channels: Int) -> AudioLayout? {
        switch channels {
        case 2: return .stereo
        case 6: return .surround51
        case 8: return .surround71
        default: return nil
        }
    }

    /// The tier by height, or by width for letterboxed pictures (1920×800
    /// is FHD). 576p is SD; 1440p is UHD.
    nonisolated static func resolution(width: Int, height: Int) -> Resolution? {
        guard width > 0 || height > 0 else { return nil }
        if height > 1100 || width > 2000 { return .uhd }
        if height > 740 || width > 1300 { return .fhd }
        if height > 600 || width > 1100 { return .hd }
        return .sd
    }

    /// The real rate, whole: a rate up to 1 short of a multiple of 10 goes
    /// up to it (29 or 29.97 → 30, 59.94 → 60); anything else rounds to the
    /// nearest whole number (23.976 → 24, 25 → 25, 50 → 50).
    nonisolated static func roundedFPS(_ fps: Double) -> Int? {
        guard fps.isFinite, fps > 1 else { return nil }
        let nextTen = (fps / 10).rounded(.up) * 10
        if nextTen - fps <= 1.0001 { return Int(nextTen) }
        return Int(fps.rounded())
    }
}

/// The row of pills: monochrome frosted glass, one per fact.
struct LiveStreamBadgeRow: View {
    let badges: LiveStreamBadges
    /// The playlist (provider account) playing, when there is more than one.
    var provider: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let resolution = badges.resolution {
                LiveStreamPill { Text(verbatim: resolution.rawValue) }
            }
            if badges.isHDR {
                LiveStreamPill { Text(verbatim: "HDR") }
            }
            if let fps = badges.fps {
                LiveStreamPill {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: "\(fps)")
                        Text(verbatim: "FPS").font(.liveTV(15, .medium)).opacity(0.7)
                    }
                }
            }
            if let audio = badges.audio {
                LiveStreamPill {
                    HStack(spacing: 7) {
                        Image(systemName: audio == .stereo ? "hifispeaker.2.fill" : "hifispeaker.and.homepod.fill")
                            .font(.liveTV(15, .semibold))
                            .opacity(0.8)
                        Text(verbatim: audio.rawValue)
                    }
                }
            }
            if let provider {
                LiveStreamPill {
                    HStack(spacing: 7) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.liveTV(15, .semibold))
                            .opacity(0.8)
                        Text(verbatim: provider)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    // As wide as the name, up to 420 pt. (A `maxWidth` frame
                    // grew to 420 whatever the name, so "Omega" sat in a pill
                    // four times its length.)
                    .modifier(LiveStreamCappedWidth(max: 420))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if let r = badges.resolution { parts.append(r.rawValue) }
        if badges.isHDR { parts.append("HDR") }
        if let fps = badges.fps { parts.append("\(fps) frames per second") }
        switch badges.audio {
        case .stereo: parts.append("Stereo audio")
        case .surround51: parts.append("5.1 surround audio")
        case .surround71: parts.append("7.1 surround audio")
        case nil: break
        }
        if let provider { parts.append("Playlist \(provider)") }
        return parts.joined(separator: ", ")
    }
}

/// Its content's own width, but never more than `max`: longer content is
/// offered `max` and truncates.
private struct LiveStreamCappedWidth: ViewModifier {
    let max: CGFloat

    func body(content: Content) -> some View {
        CappedWidthLayout(max: max) { content }
    }

    private struct CappedWidthLayout: Layout {
        let max: CGFloat

        private func width(_ proposal: ProposedViewSize, _ subview: LayoutSubview) -> CGFloat {
            let ideal = subview.sizeThatFits(.unspecified).width
            return min(ideal, max, proposal.width ?? .infinity)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let subview = subviews.first else { return .zero }
            let w = width(proposal, subview)
            return subview.sizeThatFits(ProposedViewSize(width: w, height: proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard let subview = subviews.first else { return }
            subview.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

private struct LiveStreamPill<Label: View>: View {
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .font(.liveTV(19, .bold).monospacedDigit())
            .tracking(1)
            .foregroundStyle(.white.opacity(0.96))
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(Capsule().fill(.ultraThinMaterial))
            .background(Capsule().fill(LiveTVTokens.Color.white(0.12)))
            .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }
}
#endif
